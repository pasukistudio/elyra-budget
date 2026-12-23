package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.isDeleted
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.AccountTakeover
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import de.pasukistudio.elyrabudget.sync.SyncEngine
import de.pasukistudio.elyrabudget.sync.SyncState
import de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount
import de.pasukistudio.elyrabudget.sync.noteImport
import de.pasukistudio.elyrabudget.sync.settleRestore
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId

/** Ein Backup-Import holt auch zurück, was seit der Sicherung gelöscht wurde, auch im Konto (iOS `ImportZurueckholen`). */
class BackupReviveTest {
    private val zone = ZoneId.of("Europe/Berlin")

    private fun Device.area() = repo.snapshot().households.first().id
    private fun Device.titles() = repo.snapshot().transactions.map { it.title }.sorted()
    private fun Device.add(title: String) =
        repo.saveTransaction(null, area(), null, title, BigDecimal("3.50"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
    private fun Device.remove(title: String) =
        repo.deleteTransaction(repo.snapshot().transactions.first { it.title == title }.id)
    private fun Device.backup() = BackupCodec.export(store, { files[it] }, BackupProfile("", "system", "blue", "#007AFF"), zone)

    /** Wie „Backup importieren“: ersetzen, dann vermerken. */
    private fun Device.restore(data: ByteArray) {
        val plan = BackupCodec.parse(data, zone)
        BackupCodec.apply(plan, store)
        files.clear()
        files.putAll(plan.receipts)
        state.noteImport(store, clock.toEpochMilli())
    }

    private suspend fun filled(server: FakeServer, user: String = "anna") = Device(server, user).apply {
        repo.ensureDefaultHousehold()
        add("Einkauf")
        sync()
    }

    private fun FakeServer.deleted(table: Table = Table.TRANSACTIONS) = tables.getValue(table).values.count { it.isDeleted() }

    @Test
    fun importBringsBackWhatWasDeletedSince() = runTest {
        val server = FakeServer()
        val phone = filled(server)
        phone.repo.saveBudget(null, phone.area(), "Essen", "cart.fill", "#FF9500", BigDecimal("300"), true)
        phone.sync()
        val data = phone.backup()
        phone.remove("Einkauf")
        phone.store.delete(Table.BUDGETS, phone.repo.snapshot().budgets.single().id)
        phone.sync()
        assertEquals(1, server.deleted())
        assertEquals(1, server.deleted(Table.BUDGETS))

        phone.restore(data)
        val report = phone.sync()
        assertTrue(report.problems.toString(), report.problems.isEmpty())
        assertEquals(listOf("Einkauf"), phone.titles())
        assertEquals(0, server.deleted())
        assertEquals(0, server.deleted(Table.BUDGETS))
        // Danach ist nichts mehr offen, und ein zweites Gerät bekommt den Eintrag einmal.
        assertEquals(0, phone.sync().uploaded)
        assertNull(phone.state.households.getValue(phone.area()).imported)
        val second = Device(server, "anna")
        second.sync()
        assertEquals(listOf("Einkauf"), second.titles())
        assertEquals(listOf("Essen"), second.repo.snapshot().budgets.map { it.name })
    }

    @Test
    fun importWinsOverADeletionNotYetDownloaded() = runTest {
        val server = FakeServer()
        val phone = filled(server)
        val other = Device(server, "anna")
        other.sync()
        val data = phone.backup()
        other.remove("Einkauf")
        other.sync()

        phone.restore(data)
        phone.sync()
        assertEquals(listOf("Einkauf"), phone.titles())
        other.sync()
        assertEquals(listOf("Einkauf"), other.titles())
    }

    @Test
    fun deletionAfterTheImportStays() = runTest {
        val server = FakeServer()
        val phone = filled(server)
        val other = Device(server, "anna")
        other.sync()
        phone.restore(phone.backup())

        server.clock = server.clock.plusSeconds(3_600)
        other.remove("Einkauf")
        other.sync()
        phone.sync()
        assertTrue(phone.titles().isEmpty())
        assertEquals(1, server.deleted())
    }

    /** Der Vermerk gilt einmal: Eine spätere Löschung auf diesem Gerät bleibt. */
    @Test
    fun deletingAgainAfterTheImportWorks() = runTest {
        val server = FakeServer()
        val phone = filled(server)
        val data = phone.backup()
        phone.remove("Einkauf")
        phone.sync()
        phone.restore(data)
        phone.sync()
        phone.remove("Einkauf")
        phone.sync()
        phone.sync()
        assertTrue(phone.titles().isEmpty())
        assertEquals(1, server.deleted())
    }

    @Test
    fun importBringsBackWhatAnotherMemberDeleted() = runTest {
        val server = FakeServer()
        val anna = filled(server)
        server.members.getValue(anna.area()) += "ben"
        val ben = Device(server, "ben")
        ben.sync()
        val data = anna.backup()
        ben.remove("Einkauf")
        ben.sync()
        anna.sync()
        assertTrue(anna.titles().isEmpty())

        anna.restore(data)
        assertTrue(anna.sync().problems.isEmpty())
        assertEquals(listOf("Einkauf"), anna.titles())
        ben.sync()
        assertEquals(listOf("Einkauf"), ben.titles())
    }

    /** „Aus dem Konto zurückholen“ verwirft den Vermerk: Dann gilt der Stand des Kontos. */
    @Test
    fun restoringFromTheAccountForgetsTheImport() = runTest {
        val server = FakeServer()
        val phone = filled(server)
        val data = phone.backup()
        phone.remove("Einkauf")
        phone.sync()
        phone.restore(data)
        SyncEngine.restoreMissing(phone.store, phone.state, phone.area())
        val known = phone.state.households.getValue(phone.area())
        assertNull(known.imported)
        assertNull(known.importedAt)
        phone.sync()
        assertTrue(phone.titles().isEmpty())
        assertEquals(1, server.deleted())
    }

    /** Die Schutzgrenze gilt weiter, und der Vermerk übersteht das Anhalten. */
    @Test
    fun heldDeletionsKeepTheNote() = runTest {
        val server = FakeServer()
        val phone = filled(server)
        val data = phone.backup()
        phone.remove("Einkauf")
        repeat(30) { phone.add("Neu $it") }
        phone.sync()

        phone.restore(data)
        assertEquals(30, phone.sync().heldDeletions.single().count)
        assertEquals(1, server.deleted())
        // Der Stand liegt zwischendurch als Datei auf dem Gerät.
        phone.state = Json.decodeFromString(SyncState.serializer(), Json.encodeToString(SyncState.serializer(), phone.state))
        SyncEngine.allowDeletions(phone.state, phone.area(), 30)
        assertTrue(phone.sync().heldDeletions.isEmpty())
        assertEquals(listOf("Einkauf"), phone.titles())
        assertEquals(30, server.deleted())
    }

    /** Die Datei ging mit der Löschung und kommt aus der Sicherung wieder ins Konto. */
    @Test
    fun theReceiptComesBackToo() = runTest {
        val server = FakeServer()
        val phone = filled(server)
        val row = phone.store.all(Table.TRANSACTIONS).single()
        val path = ReceiptPath.make(phone.area(), row.id(), "beleg.jpg")
        val bytes = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1, 2, 3)
        phone.files[path] = bytes
        phone.store.put(Table.TRANSACTIONS, row + (ReceiptPath.COLUMN to F.s(path)))
        phone.sync()
        val data = phone.backup()
        phone.remove("Einkauf")
        phone.sync()
        assertFalse(server.storage.containsKey(path))

        phone.restore(data)
        phone.sync()
        assertEquals(0, server.deleted())
        assertArrayEquals(bytes, server.storage[path])
        assertEquals(path, server.tables.getValue(Table.TRANSACTIONS).getValue(row.id()).toMap().str(ReceiptPath.COLUMN))
    }

    /**
     * Die Sicherung stammt von vor dem Anmelden, ihr „Persönlich“ hat eine andere Kennung als das im Konto.
     * Beide werden eins, und dieser Bereich holt zuerst die Zeilen des Kontos.
     */
    @Test
    fun importIntoTheMergedPersonalAlsoBringsBack() = runTest {
        val server = FakeServer()
        filled(server).remove("Einkauf")
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        phone.add("Kaffee")
        val data = phone.backup()
        assertTrue(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna"), phone.receiptFiles))
        phone.sync()
        phone.remove("Kaffee")
        phone.sync()
        assertEquals(1, server.deleted())

        BackupCodec.apply(BackupCodec.parse(data, zone), phone.store)
        phone.state = AccountTakeover.forgetting(phone.state, phone.store.all(Table.HOUSEHOLDS).map { it.id() }.toSet())
        assertTrue(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna"), phone.receiptFiles))
        phone.state.noteImport(phone.store, phone.clock.toEpochMilli())
        val report = phone.sync()
        assertTrue(report.problems.toString(), report.problems.isEmpty())
        assertEquals(listOf("Einkauf", "Kaffee"), phone.titles())
        assertEquals(0, server.deleted())
    }

    /** Abgemeldet eingespielt: Ein vorher entfernter Bereich kommt nach dem Anmelden zurück (#499). */
    @Test
    fun importWhileSignedOutBringsBackARemovedArea() = runTest {
        val server = FakeServer()
        val phone = filled(server)
        val data = phone.backup()
        // Der Bereich kommt erst nach der Sicherung dazu: Das Einspielen nimmt ihn vom Gerät.
        val club = phone.repo.saveHousehold(null, "Verein", "house.fill", "#007AFF", BigDecimal.ZERO)
        phone.repo.saveTransaction(null, club, null, "Beitrag", BigDecimal("5"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        phone.sync()

        BackupCodec.apply(BackupCodec.parse(data, zone), phone.store)
        assertFalse(phone.repo.snapshot().households.any { it.id == club })
        settleRestore(
            phone.store, listOf("anna"), load = { phone.state }, save = { _, state -> phone.state = state },
            at = phone.clock.toEpochMilli(), merge = {},
        )
        val other = Device(server, "anna")
        other.sync()
        other.repo.saveTransaction(null, club, null, "Vom zweiten Gerät", BigDecimal("1"), LocalDate.of(2026, 12, 2), "", TransactionType.EXPENSE)
        other.sync()

        val report = phone.sync()
        assertTrue(report.problems.toString(), report.problems.isEmpty())
        assertTrue(phone.repo.snapshot().households.any { it.id == club })
        assertEquals(listOf("Beitrag", "Einkauf", "Vom zweiten Gerät"), phone.titles())
    }

    /**
     * Zweimal abgemeldet eingespielt, erst ohne den Bereich, dann mit ihm: Was die Person danach ändert oder
     * löscht, gilt. Der Bereich ist wieder hier und darf nicht mehr zuerst aus dem Konto kommen.
     */
    @Test
    fun aSecondImportKeepsLaterEditsOfTheAreaThatIsBack() = runTest {
        val server = FakeServer()
        val phone = filled(server)
        val without = phone.backup()
        val club = phone.repo.saveHousehold(null, "Verein", "house.fill", "#007AFF", BigDecimal.ZERO)
        for (title in listOf("Beitrag", "Spende")) {
            phone.repo.saveTransaction(null, club, null, title, BigDecimal("5"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        }
        phone.sync()
        val with = phone.backup()

        suspend fun restoreSignedOut(data: ByteArray) {
            BackupCodec.apply(BackupCodec.parse(data, zone), phone.store)
            settleRestore(
                phone.store, listOf("anna"), load = { phone.state }, save = { _, state -> phone.state = state },
                at = phone.clock.toEpochMilli(), merge = {},
            )
        }
        restoreSignedOut(without)
        restoreSignedOut(with)
        val fee = phone.repo.snapshot().transactions.single { it.title == "Beitrag" }
        phone.repo.saveTransaction(fee, club, null, "Jahresbeitrag", BigDecimal("5"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        phone.remove("Spende")

        val report = phone.sync()
        assertTrue(report.problems.toString(), report.problems.isEmpty())
        assertEquals(listOf("Einkauf", "Jahresbeitrag"), phone.titles())
        val other = Device(server, "anna")
        other.sync()
        assertEquals(listOf("Einkauf", "Jahresbeitrag"), other.titles())
    }
}
