package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AreaMoveError
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import java.math.BigDecimal
import java.time.LocalDate
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** Eine Buchung zieht in einen anderen Bereich um (iOS `SwiftDataTransactionRepository.move`) und übersteht den Abgleich. */
class MoveBookingTest {
    private val day = LocalDate.of(2026, 11, 20)
    private val server = FakeServer()
    private val device = Device(server, "anna")
    private val repo get() = device.repo
    private val store get() = device.store

    /** Zwei Bereiche; der Abgleich geht nach ID, deshalb prüfen die Tests beide Richtungen. */
    private val areas = listOf("A", "B").map { repo.saveHousehold(null, it, "house.fill", "#34C759", BigDecimal.ZERO) }.sorted()
    private val directions = listOf(areas[0] to areas[1], areas[1] to areas[0])

    private fun booking(title: String): Tx = repo.snapshot().transactions.single { it.title == title }

    private fun move(tx: Tx, to: String, amount: BigDecimal = tx.amount, receipt: String? = tx.receiptPath) =
        repo.saveTransaction(tx, to, null, tx.title, amount, tx.date, tx.note, tx.type, receipt, tx.id)

    private fun live(table: Table) = server.tables.getValue(table).values.filter { it.str("deleted_at") == null }

    @Test
    fun aMovedBookingSurvivesTheSyncInBothDirections() = runTest {
        for ((from, to) in directions) {
            val title = "Von $from"
            repo.saveTransaction(null, from, null, title, BigDecimal("12.50"), day, "Notiz", TransactionType.EXPENSE)
            device.sync()
            val before = booking(title)
            move(before, to)
            repeat(3) { device.sync() }

            val after = booking(title)
            assertNotEquals(before.id, after.id)
            assertEquals(to, after.householdId)
            assertEquals(0, BigDecimal("12.50").compareTo(after.amount))
            assertEquals(before.bookedAt, after.bookedAt)
            assertEquals("Notiz", after.note)
            assertEquals(to, live(Table.TRANSACTIONS).single { it.str("title") == title }.str("household_id"))
        }
    }

    @Test
    fun anotherDeviceSeesTheMovedBookingExactlyOnce() = runTest {
        for ((from, to) in directions) {
            val title = "Von $from"
            repo.saveTransaction(null, from, null, title, BigDecimal("5"), day, "", TransactionType.EXPENSE)
            device.sync()
            val other = Device(server, "anna")
            other.sync()
            move(booking(title), to)
            repeat(2) { device.sync(); other.sync() }
            assertEquals(to, other.repo.snapshot().transactions.single { it.title == title }.householdId)
        }
    }

    @Test
    fun theCreationTimeMovesAlong() {
        val (from, to) = directions[0]
        repo.saveTransaction(null, from, null, "Alt", BigDecimal("5"), day, "", TransactionType.EXPENSE)
        val row = store.all(Table.TRANSACTIONS).single()
        store.put(Table.TRANSACTIONS, row + ("created_at" to kotlinx.serialization.json.JsonPrimitive("2026-01-02T03:04:05Z")))
        move(booking("Alt"), to)
        assertEquals("2026-01-02T03:04:05Z", store.all(Table.TRANSACTIONS).single().str("created_at"))
    }

    @Test
    fun theReceiptMovesAlong() = runTest {
        for ((from, to) in directions) {
            val title = "Von $from"
            val id = java.util.UUID.randomUUID().toString()
            val oldPath = ReceiptPath.make(from, id, "kasse.jpg")
            device.files[oldPath] = byteArrayOf(1, 2, 3)
            repo.saveTransaction(null, from, null, title, BigDecimal("5"), day, "", TransactionType.EXPENSE, oldPath, id)
            device.sync()
            assertTrue(oldPath in server.storage)

            move(booking(title), to)
            repeat(2) { device.sync() }

            val after = booking(title)
            val path = after.receiptPath!!
            assertTrue(ReceiptPath.belongs(path, to, after.id))
            assertEquals("kasse.jpg", ReceiptPath.filename(path))
            assertArrayEquals(byteArrayOf(1, 2, 3), server.storage[path])
            assertFalse("Die alte Datei ist weg", oldPath in server.storage)
            val other = Device(server, "anna")
            other.sync()
            assertArrayEquals(byteArrayOf(1, 2, 3), other.files[path])
        }
    }

    @Test
    fun aReceiptAddedWhileMovingLandsInTheFolderOfTheNewBooking() {
        val (from, to) = directions[0]
        repo.saveTransaction(null, from, null, "Neu", BigDecimal("5"), day, "", TransactionType.EXPENSE)
        val before = booking("Neu")
        // So legt der offene Editor ihn ab: schon der neue Bereich, noch die alte ID.
        val added = ReceiptPath.make(to, before.id, "neu.pdf")
        device.files[added] = byteArrayOf(9)
        move(before, to, receipt = added)
        val after = booking("Neu")
        assertTrue(ReceiptPath.belongs(after.receiptPath!!, to, after.id))
        assertArrayEquals(byteArrayOf(9), device.files[after.receiptPath])
    }

    @Test
    fun withoutTheReceiptFileNothingMoves() {
        val (from, to) = directions[0]
        val id = java.util.UUID.randomUUID().toString()
        val path = ReceiptPath.make(from, id, "fehlt.jpg")
        repo.saveTransaction(null, from, null, "Beleg", BigDecimal("5"), day, "", TransactionType.EXPENSE, path, id)
        assertThrows(AreaMoveError::class.java) { move(booking("Beleg"), to) }
        val after = booking("Beleg")
        assertEquals(id, after.id)
        assertEquals(from, after.householdId)
        assertEquals(path, after.receiptPath)
    }

    @Test
    fun theRoundUpIsMadeAgainInTheNewArea() = runTest {
        areas.forEach { repo.saveAreaOptions(it, 70, 100, true) }
        for ((from, to) in directions) {
            val title = "Von $from"
            repo.saveTransaction(null, from, null, title, BigDecimal("4.30"), day, "", TransactionType.EXPENSE)
            device.sync()
            val oldContribution = booking(title).roundUpContributionId!!
            move(booking(title), to)
            repeat(3) { device.sync() }

            val after = booking(title)
            assertEquals(0, BigDecimal("5").compareTo(after.amount))
            assertEquals(0, BigDecimal("4.3").compareTo(after.roundUpOriginal))
            assertNotEquals(oldContribution, after.roundUpContributionId)
            assertNull(store.get(Table.CONTRIBUTIONS, oldContribution))
            val contribution = store.get(Table.CONTRIBUTIONS, after.roundUpContributionId!!)!!
            assertEquals(to, contribution.str("household_id"))
            assertEquals(0, BigDecimal("0.7").compareTo(contribution.dec("amount")))
            assertNotNull(live(Table.CONTRIBUTIONS).single { it.id() == contribution.id() })
            assertTrue(live(Table.CONTRIBUTIONS).none { it.id() == oldContribution })
        }
    }

    @Test
    fun aBookingFromAFixedCostStaysInItsArea() {
        val (from, to) = directions[0]
        repo.saveFixedCost(null, from, null, "Miete", BigDecimal("700"), Frequency.MONTHLY, Schedule.FIXED_DAY, day, false, "")
        repo.bookFixedCostNow(repo.snapshot().fixedCosts.single(), day)
        assertThrows(AreaMoveError::class.java) { move(booking("Miete"), to) }
        assertEquals(from, booking("Miete").householdId)
        assertNotNull(booking("Miete").fixedCostId)
    }

    @Test
    fun aBookingFromASavingsGoalStaysInItsArea() {
        val (from, to) = directions[0]
        repo.saveGoal(
            null, from, "Urlaub", false, BigDecimal("600"), null, BigDecimal.ZERO, "airplane", "#34C759",
            false, day, Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        repo.addContribution(repo.snapshot().goals.single(), BigDecimal("50"), day, "")
        assertThrows(AreaMoveError::class.java) { move(booking("Urlaub"), to) }
        assertEquals(from, booking("Urlaub").householdId)
        assertEquals(0, BigDecimal("50").compareTo(repo.snapshot().goals.single().saved))
    }
}
