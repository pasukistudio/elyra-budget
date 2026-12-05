package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupPlan
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import de.pasukistudio.elyrabudget.sync.SyncEngine
import java.math.BigDecimal
import java.time.LocalDate
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Belege kommen mit dem Abgleich aufs Gerät und gehen bei Sicherung und Wiederherstellen nicht verloren. */
class ReceiptSyncTest {
    private val txId = "11111111-1111-1111-1111-111111111111"

    private fun withReceipt(server: FakeServer): Triple<Device, String, String> {
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        val h = a.repo.snapshot().households.first().id
        val path = ReceiptPath.make(h, txId, "a.jpg")
        a.files[path] = byteArrayOf(1, 2, 3)
        a.repo.saveTransaction(null, h, null, "Kasse", BigDecimal("5"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE, path, txId)
        return Triple(a, h, path)
    }

    @Test
    fun aSecondDeviceGetsTheReceiptWithTheSync() = runTest {
        val server = FakeServer()
        val (a, _, path) = withReceipt(server)
        a.sync()
        val b = Device(server, "anna")
        b.sync()
        assertArrayEquals(byteArrayOf(1, 2, 3), b.files[path])
    }

    @Test
    fun missingReceiptsCanBeFetchedBeforeABackup() = runTest {
        val server = FakeServer()
        val (a, _, path) = withReceipt(server)
        a.sync()
        a.files.clear()
        assertEquals(0, SyncEngine.fetchMissingReceipts(a.store, server.backend("anna"), a.receiptFiles))
        assertArrayEquals(byteArrayOf(1, 2, 3), a.files[path])
    }

    @Test
    fun aFailingServerIsCountedNotSwallowed() = runTest {
        val server = FakeServer()
        val (a, _, _) = withReceipt(server)
        a.sync()
        a.files.clear()
        val broken = object : de.pasukistudio.elyrabudget.sync.SyncBackend by server.backend("anna") {
            override suspend fun downloadReceipt(path: String): ByteArray? = throw java.io.IOException("offline")
        }
        assertEquals(1, SyncEngine.fetchMissingReceipts(a.store, broken, a.receiptFiles))
    }

    @Test
    fun restoringABackupWithoutTheReceiptKeepsThePathAndTheServerFile() = runTest {
        val server = FakeServer()
        val (a, _, path) = withReceipt(server)
        a.sync()
        assertTrue(server.storage.containsKey(path))
        // Die Sicherung kennt die Buchung, aber nicht den Beleg.
        val rows = Table.entries.associateWith { table ->
            a.store.all(table).map { row ->
                if (table == Table.TRANSACTIONS) row + ("receipt_path" to F.nul) else row
            }
        }
        BackupCodec.apply(BackupPlan(rows, emptyMap(), null), a.store)
        assertEquals(path, a.repo.snapshot().transactions.single().receiptPath)
        a.sync()
        assertTrue("Die Serverdatei bleibt", server.storage.containsKey(path))
        assertEquals(path, a.repo.snapshot().transactions.single().receiptPath)
    }
}
