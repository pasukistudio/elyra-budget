package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import org.junit.Test

class SyncEngineTest {
    private fun Device.household(): String = repo.snapshot().households.first().id

    private fun Device.addTransaction(title: String, amount: String, date: LocalDate = LocalDate.of(2026, 12, 1)) =
        repo.saveTransaction(null, household(), null, title, BigDecimal(amount), date, "", TransactionType.EXPENSE)

    @Test
    fun idsMatchTheIosApp() {
        assertEquals(
            "27743e49-0f26-5007-9672-ee2c97cd22fc",
            DeterministicId.allocation("11111111-2222-3333-4444-555555555555", LocalDate.of(2026, 12, 1)),
        )
        assertEquals(
            "df306cdb-c861-5af5-81d8-1155411e846d",
            DeterministicId.uuid("fixedcost-booking|" + DeterministicId.marker("aaaaaaaa-2222-3333-4444-555555555555", LocalDate.of(2026, 3, 7))).toString(),
        )
    }

    @Test
    fun uploadsThenSecondRunSendsNothing() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        phone.addTransaction("Brot", "3.50")
        val first = phone.sync()
        assertEquals(2, first.uploaded) // Bereich und Buchung
        assertEquals(0, phone.sync().uploaded)
        assertEquals(1, server.tables.getValue(Table.TRANSACTIONS).size)
    }

    @Test
    fun secondDeviceReceivesAndChangesComeBack() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.addTransaction("Brot", "3.50")
        a.sync()

        val b = Device(server, "anna")
        b.sync()
        assertEquals(listOf("Brot"), b.repo.snapshot().transactions.map { it.title })
        assertEquals(0, b.sync().uploaded)

        val tx = b.repo.snapshot().transactions.single()
        b.repo.saveTransaction(tx, tx.householdId, null, "Brötchen", BigDecimal("4.20"), tx.date, "", TransactionType.EXPENSE)
        assertEquals(1, b.sync().uploaded)
        a.sync()
        assertEquals(listOf("Brötchen"), a.repo.snapshot().transactions.map { it.title })
        assertEquals(BigDecimal("4.20"), a.repo.snapshot().transactions.single().amount)
    }

    @Test
    fun deletionTravelsAndStaysDeleted() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.addTransaction("Brot", "3.50")
        a.sync()
        val b = Device(server, "anna")
        b.sync()

        a.repo.deleteTransaction(a.repo.snapshot().transactions.single().id)
        val report = a.sync()
        assertEquals(1, report.deletedRemotely)
        b.sync()
        assertTrue(b.repo.snapshot().transactions.isEmpty())
        // Danach keine Rückkehr.
        assertEquals(0, b.sync().uploaded)
        assertTrue(a.repo.snapshot().transactions.isEmpty())
    }

    @Test
    fun localChangeIsNotOverwrittenByPull() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.addTransaction("Brot", "3.50")
        a.sync()
        val b = Device(server, "anna")
        b.sync()

        // b ändert offline, a ändert dieselbe Zeile und lädt hoch.
        val onB = b.repo.snapshot().transactions.single()
        b.repo.saveTransaction(onB, onB.householdId, null, "Von B", BigDecimal("1"), onB.date, "", TransactionType.EXPENSE)
        val onA = a.repo.snapshot().transactions.single()
        a.repo.saveTransaction(onA, onA.householdId, null, "Von A", BigDecimal("2"), onA.date, "", TransactionType.EXPENSE)
        a.sync()
        // b lädt erst hoch, dann herunter: die zuletzt eingetroffene Zeile gewinnt.
        b.sync()
        a.sync()
        assertEquals("Von B", a.repo.snapshot().transactions.single().title)
        assertEquals("Von B", b.repo.snapshot().transactions.single().title)
    }

    @Test
    fun automaticBookingsAreTheSameOnBothDevices() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.repo.saveFixedCost(
            null, a.household(), null, "Miete", BigDecimal("700"), Frequency.MONTHLY, Schedule.FIXED_DAY,
            LocalDate.of(2026, 9, 1), true, "",
        )
        a.sync()
        val b = Device(server, "anna")
        b.sync()
        val today = LocalDate.of(2026, 12, 2)
        assertEquals(4, a.repo.processAutomaticBookings(today))
        assertEquals(4, b.repo.processAutomaticBookings(today))
        a.sync(); b.sync(); a.sync()
        // Gleiche IDs: auf dem Server liegen vier Buchungen, nicht acht.
        assertEquals(4, server.tables.getValue(Table.TRANSACTIONS).size)
        assertEquals(4, a.repo.snapshot().transactions.size)
        assertEquals(4, b.repo.snapshot().transactions.size)
    }

    @Test
    fun deletedAutomaticBookingIsNotBookedAgain() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.repo.saveFixedCost(
            null, a.household(), null, "Miete", BigDecimal("700"), Frequency.MONTHLY, Schedule.FIXED_DAY,
            LocalDate.of(2026, 11, 1), true, "",
        )
        val today = LocalDate.of(2026, 12, 2)
        a.repo.processAutomaticBookings(today)
        a.repo.deleteTransaction(a.repo.snapshot().transactions.first().id)
        assertEquals(0, a.repo.processAutomaticBookings(today))
        assertEquals(1, a.repo.snapshot().transactions.size)
    }

    @Test
    fun monthlyBudgetUsesDerivedId() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        val h = a.household()
        a.repo.setMonthlyBudget(h, YearMonth.of(2026, 12), BigDecimal("1200"))
        a.sync()
        val id = DeterministicId.allocation(h, LocalDate.of(2026, 12, 1))
        assertTrue(server.tables.getValue(Table.ALLOCATIONS).containsKey(id))
        assertEquals(BigDecimal("1200.00"), a.repo.snapshot().allocations[h to YearMonth.of(2026, 12)])
    }

    @Test
    fun wipedStoreDoesNotEmptyTheServer() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        repeat(30) { a.addTransaction("Eintrag $it", "1") }
        a.sync()
        val wiped = Device(server, "anna")
        wiped.state = a.state
        // Bereich ist noch da, aber alle Buchungen fehlen lokal.
        wiped.store.put(Table.HOUSEHOLDS, a.store.get(Table.HOUSEHOLDS, a.household())!!)
        val report = wiped.sync()
        assertTrue(report.problems.isNotEmpty())
        assertEquals(30, server.tables.getValue(Table.TRANSACTIONS).values.count { it["deleted_at"] == null })
    }

    @Test
    fun accountSettingsFollowTheAccount() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.settings.values[de.pasukistudio.elyrabudget.sync.AccountTable.PROFILES] = mapOf("display_name" to "Anna")
        a.sync()
        val b = Device(server, "anna")
        b.settings.values[de.pasukistudio.elyrabudget.sync.AccountTable.PROFILES] = mapOf("display_name" to "")
        b.sync()
        assertEquals("Anna", b.settings.values[de.pasukistudio.elyrabudget.sync.AccountTable.PROFILES]!!["display_name"])
    }

    @Test
    fun deletingABookingOfAnotherDeviceRemovesItsReceiptFromTheServer() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        val h = a.household()
        val path = de.pasukistudio.elyrabudget.sync.ReceiptPath.make(h, "22222222-2222-2222-2222-222222222222", "a.jpg")
        a.files[path] = byteArrayOf(1, 2, 3)
        a.repo.saveTransaction(null, h, null, "Kasse", BigDecimal("5"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE, path, "22222222-2222-2222-2222-222222222222")
        a.sync()
        assertTrue(server.storage.containsKey(path))
        // Das zweite Gerät hat die Buchung nur geladen und löscht sie.
        val b = Device(server, "anna")
        b.sync()
        b.repo.deleteTransaction(b.repo.snapshot().transactions.single().id)
        b.sync()
        assertTrue(server.storage.isEmpty())
        assertTrue(b.repo.snapshot().transactions.isEmpty())
        // Das erste Gerät übernimmt die Löschung und lädt die Datei nicht wieder hoch.
        a.sync()
        assertTrue(a.repo.snapshot().transactions.isEmpty())
        assertTrue(server.storage.isEmpty())
    }

    @Test
    fun receiptIsUploadedBeforeTheRowAndReplacedFilesAreRemoved() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        val h = a.household()
        val first = de.pasukistudio.elyrabudget.sync.ReceiptPath.make(h, "11111111-1111-1111-1111-111111111111", "a.jpg")
        a.files[first] = byteArrayOf(1, 2, 3)
        a.repo.saveTransaction(null, h, null, "Kasse", BigDecimal("5"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE, first, "11111111-1111-1111-1111-111111111111")
        a.sync()
        assertTrue(server.storage.containsKey(first))
        val tx = a.repo.snapshot().transactions.single()
        val second = de.pasukistudio.elyrabudget.sync.ReceiptPath.make(h, tx.id, "b.jpg")
        a.files[second] = byteArrayOf(4)
        a.repo.saveTransaction(tx, h, null, "Kasse", BigDecimal("5"), tx.date, "", TransactionType.EXPENSE, second)
        a.sync()
        assertTrue(server.storage.containsKey(second))
        assertTrue(!server.storage.containsKey(first))
        // Ein zweites Gerät kennt den Pfad und lädt ihn nicht erneut hoch.
        val b = Device(server, "anna")
        b.sync()
        assertEquals(second, b.repo.snapshot().transactions.single().receiptPath)
        assertEquals(0, b.sync().uploaded)
        // Löschen entfernt die Datei.
        a.repo.deleteTransaction(tx.id)
        a.sync()
        assertTrue(server.storage.isEmpty())
    }

    @Test
    fun refusedReceiptStillSendsTheBooking() = runTest {
        val server = FakeServer()
        server.storageFull = true
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        val h = a.household()
        val path = de.pasukistudio.elyrabudget.sync.ReceiptPath.make(h, "22222222-2222-2222-2222-222222222222", "a.jpg")
        a.files[path] = byteArrayOf(1)
        a.repo.saveTransaction(null, h, null, "Kasse", BigDecimal("5"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE, path, "22222222-2222-2222-2222-222222222222")
        val report = a.sync()
        assertEquals(1, report.skippedReceipts)
        val onServer = server.tables.getValue(Table.TRANSACTIONS).values.single()
        assertTrue(onServer["receipt_path"] == null || onServer["receipt_path"] is kotlinx.serialization.json.JsonNull)
        // Beim nächsten Mal wird nicht erneut versucht.
        assertEquals(0, a.sync().skippedReceipts)
    }
}
