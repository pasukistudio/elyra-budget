package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.sync.SyncEngine
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import kotlinx.serialization.json.JsonPrimitive

/** Die Konfliktregel: Eine ältere Änderung überschreibt keine neuere Zeile (iOS Befund 10, Paket H7). */
class SyncConflictTest {
    private fun at(time: String) = Instant.parse("2026-12-0${time}Z")
    private fun Device.household() = repo.snapshot().households.first().id
    private fun Device.add(title: String) =
        repo.saveTransaction(null, household(), null, title, BigDecimal("3.50"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
    private fun Device.rename(title: String) {
        val tx = repo.snapshot().transactions.single()
        repo.saveTransaction(tx, tx.householdId, null, title, tx.amount, tx.date, "", TransactionType.EXPENSE)
    }
    private fun Device.titles() = repo.snapshot().transactions.map { it.title }
    private fun FakeServer.titles() = tables.getValue(Table.TRANSACTIONS).values.map { (it["title"] as JsonPrimitive).content }

    /** Zwei Geräte mit einer abgeglichenen Buchung "Brot". */
    private suspend fun pair(server: FakeServer): Pair<Device, Device> {
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.add("Brot")
        a.sync()
        val b = Device(server, "anna")
        b.sync()
        return a to b
    }

    @Test
    fun olderLocalChangeLosesAgainstNewerServerRow() = runTest {
        val server = FakeServer()
        val (a, b) = pair(server)
        // Gerät B ändert offline um 09:00 und bemerkt es.
        b.clock = at("1T09:00:00"); b.rename("Offline-Name"); b.noteChanges()
        // Gerät A ändert später (10:00) und lädt hoch.
        server.clock = at("1T10:00:00"); a.rename("Neuer Name"); a.sync()
        val report = b.sync()
        assertEquals(1, report.supersededLocally)
        assertEquals(listOf("Neuer Name"), server.titles())
        assertEquals(listOf("Neuer Name"), b.titles())
        // Danach ist Ruhe.
        assertEquals(0, b.sync().uploaded)
    }

    @Test
    fun newerLocalChangeWinsAgainstOlderServerRow() = runTest {
        val server = FakeServer()
        val (a, b) = pair(server)
        server.clock = at("1T09:00:00"); a.rename("Älter"); a.sync()
        b.clock = at("1T10:00:00"); b.rename("Neuer"); b.noteChanges()
        val report = b.sync()
        assertEquals(0, report.supersededLocally)
        assertEquals(listOf("Neuer"), server.titles())
        a.sync()
        assertEquals(listOf("Neuer"), a.titles())
    }

    @Test
    fun changeDatedOnlyAtSyncTimeWinsLikeOnIos() = runTest {
        // Ohne vorheriges noteChanges() wird die Änderung erst beim Abgleich datiert.
        val server = FakeServer()
        val (a, b) = pair(server)
        server.clock = at("1T09:00:00"); a.rename("Server"); a.sync()
        b.clock = at("1T10:00:00"); b.rename("Lokal")
        b.sync()
        assertEquals(listOf("Lokal"), server.titles())
    }

    @Test
    fun deletionHereIsNotHeldBackByNewerServerChange() = runTest {
        // Wie iOS: Eine Löschung geht hoch; die Regel gilt für geänderte Zeilen.
        val server = FakeServer()
        val (a, b) = pair(server)
        server.clock = at("1T10:00:00"); a.rename("Neu"); a.sync()
        b.repo.deleteTransaction(b.repo.snapshot().transactions.single().id)
        b.noteChanges()
        b.sync()
        assertEquals(0, b.sync().uploaded)
        assertTrue(server.tables.getValue(Table.TRANSACTIONS).values.single()["deleted_at"].let { it != null && it !is kotlinx.serialization.json.JsonNull })
    }

    @Test
    fun serverDeletionWinsAgainstOlderLocalChange() = runTest {
        val server = FakeServer()
        val (a, b) = pair(server)
        b.clock = at("1T09:00:00"); b.rename("Offline"); b.noteChanges()
        server.clock = at("1T10:00:00")
        a.repo.deleteTransaction(a.repo.snapshot().transactions.single().id)
        a.sync()
        b.sync()
        assertTrue(a.titles().isEmpty())
        assertTrue(b.titles().isEmpty())
    }

    @Test
    fun firstSyncWithoutServerVersionUploadsEverything() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.add("Brot")
        val report = a.sync()
        assertEquals(0, report.supersededLocally)
        assertEquals(2, report.uploaded)
        assertEquals(listOf("Brot"), server.titles())
    }

    @Test
    fun manyRowsInPortionsKeepTheConflictRule() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        repeat(1200) { a.add("Eintrag $it") }
        a.sync()
        val b = Device(server, "anna")
        b.sync()
        // B ändert alle 1200 offline um 09:00.
        b.clock = at("1T09:00:00")
        b.repo.snapshot().transactions.forEach { tx ->
            b.repo.saveTransaction(tx, tx.householdId, null, "B ${tx.title}", tx.amount, tx.date, "", TransactionType.EXPENSE)
        }
        b.noteChanges()
        // A ändert die ersten 600 (nach ID sortiert) später.
        server.clock = at("1T10:00:00")
        val newer = a.repo.snapshot().transactions.sortedBy { it.id }.take(600)
        newer.forEach { tx ->
            a.repo.saveTransaction(tx, tx.householdId, null, "A ${tx.title}", tx.amount, tx.date, "", TransactionType.EXPENSE)
        }
        a.sync()
        val report = b.sync()
        assertEquals(600, report.supersededLocally)
        val serverTitles = server.titles()
        assertEquals(600, serverTitles.count { it.startsWith("A ") })
        assertEquals(600, serverTitles.count { it.startsWith("B ") })
        assertEquals(serverTitles.sorted(), b.titles().sorted())
        assertEquals(0, b.sync().uploaded)
    }

    @Test
    fun serverWinsRule() {
        val base = "2026-12-01T08:00:00Z"
        val changed = at("1T09:00:00")
        assertTrue(SyncEngine.serverWins(base, "2026-12-01T10:00:00+00:00", changed))
        assertFalse(SyncEngine.serverWins(base, "2026-12-01T08:30:00Z", changed))
        // Dieselbe Zeit in anderer Schreibweise ist keine Änderung.
        assertFalse(SyncEngine.serverWins(base, "2026-12-01T08:00:00.000000+00:00", changed))
        assertFalse(SyncEngine.serverWins(null, "2026-12-01T10:00:00Z", changed))
        assertFalse(SyncEngine.serverWins(base, null, changed))
        assertFalse(SyncEngine.serverWins(base, "2026-12-01T10:00:00Z", null))
    }
}
