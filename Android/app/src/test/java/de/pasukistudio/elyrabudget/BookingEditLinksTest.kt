package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.str
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Buchung bearbeiten führt Einzahlung und Marken nach (iOS `TransactionRepository.update`). */
class BookingEditLinksTest {
    private val start = LocalDate.of(2026, 11, 1)
    private val store = MemoryStore()
    private val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
    private val household: String

    init {
        repo.ensureDefaultHousehold()
        household = repo.snapshot().households.single().id
    }

    private fun plan() {
        repo.saveGoal(
            null, household, "Urlaub", false, BigDecimal("600"), null, BigDecimal("50"), "airplane", "#34C759",
            false, start, Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        val goal = store.all(Table.SAVINGS_GOALS).single()
        store.put(Table.SAVINGS_GOALS, goal + ("automatic_booking" to F.b(true)))
        repo.processAutomaticBookings(start)
    }

    private fun booking() = repo.snapshot().transactions.single()
    private fun saved() = repo.snapshot().goals.single().saved

    private fun edit(tx: Tx, amount: String, type: TransactionType = tx.type, date: LocalDate = tx.date) =
        repo.saveTransaction(tx, household, tx.budgetId, tx.title, BigDecimal(amount), date, tx.note, type)

    @Test
    fun changingTheAmountOfASavingsBookingChangesTheDeposit() {
        plan()
        assertEquals(0, BigDecimal("50").compareTo(saved()))
        edit(booking(), "30")
        assertEquals(0, BigDecimal("30").compareTo(saved()))
        assertEquals(0, BigDecimal("30").compareTo(store.all(Table.CONTRIBUTIONS).single().dec("amount")))
    }

    @Test
    fun turningASavingsBookingIntoIncomeRemovesTheDepositAndDoesNotBookItAgain() {
        plan()
        edit(booking(), "50", TransactionType.INCOME)
        val tx = store.all(Table.TRANSACTIONS).single()
        assertNull(tx.str("savings_goal_id"))
        assertNull(tx.str("savings_contribution_id"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).count { it.str("deleted_at") == null })
        repo.processAutomaticBookings(start)
        assertEquals("Der Termin bleibt übersprungen", 1, store.all(Table.TRANSACTIONS).size)
        assertEquals(0, BigDecimal.ZERO.compareTo(saved()))
    }

    @Test
    fun fixedCostCoverFollowsTheNewAmountButNeverExceedsIt() {
        repo.saveFixedCost(null, household, null, "Miete", BigDecimal("50"), Frequency.MONTHLY, Schedule.FIXED_DAY, start, true, "")
        val cost = repo.snapshot().fixedCosts.single()
        repo.saveGoal(
            null, household, "Miete sparen", false, BigDecimal("600"), null, BigDecimal("50"), "banknote", "#34C759",
            false, start, Frequency.MONTHLY, Schedule.FIXED_DAY, cost.id, setFixedCost = true,
        )
        store.put(Table.SAVINGS_GOALS, store.all(Table.SAVINGS_GOALS).single() + ("automatic_booking" to F.b(true)))
        repo.processAutomaticBookings(start)
        val rent = repo.snapshot().transactions.single { it.title == "Miete" }
        assertEquals(0, BigDecimal("50").compareTo(rent.goalCovered))
        edit(rent, "20")
        val after = repo.snapshot().transactions.single { it.title == "Miete" }
        assertEquals(0, BigDecimal("20").compareTo(after.goalCovered))
        assertTrue(store.all(Table.CONTRIBUTIONS).any { (it.dec("amount") ?: BigDecimal.ZERO).compareTo(BigDecimal("-20")) == 0 })
    }

    @Test
    fun turningAnAutomaticFixedCostBookingIntoIncomeDetachesItAndSkipsTheDate() {
        repo.saveFixedCost(null, household, null, "Miete", BigDecimal("700"), Frequency.MONTHLY, Schedule.FIXED_DAY, start, true, "")
        repo.processAutomaticBookings(start)
        val rent = repo.snapshot().transactions.single()
        edit(rent, "700", TransactionType.INCOME)
        val tx = store.all(Table.TRANSACTIONS).single()
        assertNull(tx.str("fixed_cost_id"))
        assertNull(tx.str("fixed_cost_occurrence_date"))
        repo.processAutomaticBookings(start)
        assertEquals("Der Termin wird nicht neu gebucht", 1, store.all(Table.TRANSACTIONS).size)
    }

    /** Ein Sparziel mit 50 eingezahlt und 20 wieder ausgezahlt; gibt die Buchung der Auszahlung zurück. */
    private fun withdrawal(): Tx {
        repo.saveGoal(
            null, household, "Urlaub", false, BigDecimal("600"), null, BigDecimal.ZERO, "airplane", "#34C759",
            false, start, Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        repo.addContribution(repo.snapshot().goals.single(), BigDecimal("50"), start, "")
        repo.addContribution(repo.snapshot().goals.single(), BigDecimal("-20"), start.plusDays(5), "")
        assertEquals(0, BigDecimal("30").compareTo(saved()))
        return repo.snapshot().transactions.single { it.type == TransactionType.REFUND }
    }

    @Test
    fun savingAWithdrawalUnchangedKeepsItInTheGoal() {
        val tx = withdrawal()
        edit(tx, "20")
        assertEquals(0, BigDecimal("30").compareTo(saved()))
        val after = store.get(Table.TRANSACTIONS, tx.id)!!
        assertNotNull(after.str("savings_contribution_id"))
        assertNotNull(after.str("savings_goal_id"))
    }

    @Test
    fun changingAWithdrawalMovesAmountAndDateInTheGoal() {
        val tx = withdrawal()
        edit(tx, "35", date = start.plusDays(2))
        assertEquals(0, BigDecimal("15").compareTo(saved()))
        val after = store.get(Table.TRANSACTIONS, tx.id)!!
        val contribution = store.get(Table.CONTRIBUTIONS, after.str("savings_contribution_id")!!)!!
        assertEquals(0, BigDecimal("-35").compareTo(contribution.dec("amount")))
        assertEquals(after.str("booked_at"), contribution.str("booked_at"))
    }

    @Test
    fun convertingAWithdrawalTakesItOutOfTheGoal() {
        for (type in listOf(TransactionType.INCOME, TransactionType.EXPENSE)) {
            store.clearAll()
            repo.saveHousehold(null, "Test", "house.fill", "#34C759", BigDecimal.ZERO)
            val area = repo.snapshot().households.single().id
            repo.saveGoal(
                null, area, "Urlaub", false, BigDecimal("600"), null, BigDecimal.ZERO, "airplane", "#34C759",
                false, start, Frequency.MONTHLY, Schedule.FIXED_DAY,
            )
            repo.addContribution(repo.snapshot().goals.single(), BigDecimal("50"), start, "")
            repo.addContribution(repo.snapshot().goals.single(), BigDecimal("-20"), start, "")
            val tx = repo.snapshot().transactions.single { it.type == TransactionType.REFUND }
            repo.saveTransaction(tx, area, null, tx.title, tx.amount, tx.date, tx.note, type)
            assertEquals("$type", 0, BigDecimal("50").compareTo(saved()))
            assertNull(store.get(Table.TRANSACTIONS, tx.id)!!.str("savings_contribution_id"))
        }
    }

    @Test
    fun convertingADepositIntoARefundTakesItOutOfTheGoal() {
        plan()
        edit(booking(), "50", TransactionType.REFUND)
        assertEquals(0, BigDecimal.ZERO.compareTo(saved()))
        assertNull(store.all(Table.TRANSACTIONS).single().str("savings_contribution_id"))
    }

    /** Fixkoste von Hand mit Sparziel: 80 gespart, der Termin am 1.11. über 50 gebucht. */
    private fun coveredByHand(): Tx {
        repo.saveFixedCost(null, household, null, "Miete", BigDecimal("50"), Frequency.MONTHLY, Schedule.FIXED_DAY, start, false, "")
        val cost = repo.snapshot().fixedCosts.single()
        repo.saveGoal(
            null, household, "Miete sparen", false, BigDecimal("600"), null, BigDecimal.ZERO, "banknote", "#34C759",
            false, start, Frequency.MONTHLY, Schedule.FIXED_DAY, cost.id, setFixedCost = true,
        )
        repo.addContribution(repo.snapshot().goals.single(), BigDecimal("80"), start.minusDays(5), "", booking = false)
        repo.bookFixedCostNow(cost, start)
        return booking()
    }

    private fun assertOccurrenceStillBooked(savedAfter: String) {
        assertEquals(emptyList<Any>(), repo.pendingManualBookings(start.plusDays(10)))
        assertEquals(1, store.all(Table.CONTRIBUTIONS).count { it.dec("amount")!!.signum() < 0 })
        assertEquals(0, BigDecimal(savedAfter).compareTo(saved()))
        assertEquals("2026-11-01", store.all(Table.TRANSACTIONS).single().str("fixed_cost_occurrence_date"))
        assertEquals("2026-11-01", store.all(Table.CONTRIBUTIONS).single { it.dec("amount")!!.signum() < 0 }.str("occurrence_date"))
    }

    @Test
    fun movingACoveredFixedCostBookingKeepsItsOccurrence() {
        val tx = coveredByHand()
        edit(tx, "50", date = start.plusDays(3))
        assertEquals(start.plusDays(3), booking().date)
        assertOccurrenceStillBooked("30")
    }

    @Test
    fun changingTheAmountOfAMovedCoveredBookingKeepsItsOccurrence() {
        val tx = coveredByHand()
        edit(tx, "50", date = start.plusDays(3))
        edit(booking(), "40")
        assertOccurrenceStillBooked("40")
    }
}
