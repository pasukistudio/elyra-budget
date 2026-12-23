package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.str
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Ein- und Auszahlungen von Hand buchen wie in der iOS-App eine Ausgabe bzw. Rückerstattung. */
class SavingsBookingTest {
    private val day = LocalDate.of(2026, 12, 5)
    private val store = MemoryStore()
    private val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
    private lateinit var household: String

    private fun goal(): de.pasukistudio.elyrabudget.data.Goal {
        repo.ensureDefaultHousehold()
        household = repo.snapshot().households.single().id
        repo.saveGoal(
            null, household, "Notgroschen", true, null, null, BigDecimal.ZERO,
            "banknote", "#34C759", false, day, Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        return repo.snapshot().goals.single()
    }

    private fun budget(): String {
        repo.saveBudget(null, household, "Alltag", "cart", "#007AFF", BigDecimal("500"), false)
        return repo.snapshot().budgets.single().id
    }

    /** Ein Sparziel aus der Einführung hat die gezeigte Rate und bucht erst am Monatsersten (#491). */
    @Test
    fun exampleGoalFromOnboardingSavesMonthly() {
        repo.ensureDefaultHousehold()
        val area = repo.snapshot().households.single().id
        de.pasukistudio.elyrabudget.ui.saveExampleGoal(repo, area, "Notgroschen", BigDecimal(3000), BigDecimal(100), "banknote", "#34C759", day)
        val goal = repo.snapshot().goals.single()
        assertTrue(goal.automatic)
        assertEquals(0, BigDecimal(100).compareTo(goal.contributionAmount))
        assertEquals(Schedule.FIRST, goal.schedule)
        assertEquals(day.plusMonths(1).withDayOfMonth(1), goal.anchorDate)
        assertTrue(store.all(Table.CONTRIBUTIONS).isEmpty())
    }

    @Test
    fun depositBooksAnExpenseInTheChosenBudget() {
        val goal = goal()
        val budget = budget()
        repo.addContribution(goal, BigDecimal("100"), day, "", budget)
        val tx = store.all(Table.TRANSACTIONS).single()
        assertEquals("expense", tx.str("type"))
        assertEquals(0, BigDecimal(100).compareTo(tx.dec("amount")))
        assertEquals(budget, tx.str("budget_id"))
        assertEquals("Notgroschen", tx.str("title"))
        val contribution = store.all(Table.CONTRIBUTIONS).single()
        assertEquals(tx.str("id"), contribution.str("transaction_id"))
        assertEquals(contribution.str("id"), tx.str("savings_contribution_id"))
        assertEquals(goal.id, tx.str("savings_goal_id"))
    }

    @Test
    fun withdrawalBooksARefund() {
        val goal = goal()
        val budget = budget()
        repo.addContribution(goal, BigDecimal("100"), day, "", budget)
        val saved = repo.snapshot().goals.single()
        repo.addContribution(saved, BigDecimal("-40"), day, "", budget)
        val refund = store.all(Table.TRANSACTIONS).single { it.str("type") == "refund" }
        assertEquals(0, BigDecimal(40).compareTo(refund.dec("amount")))
        assertEquals(budget, refund.str("budget_id"))
        assertEquals(0, BigDecimal(60).compareTo(repo.snapshot().goals.single().saved))
    }

    @Test
    fun withoutBudgetTheBookingHasNone() {
        val goal = goal()
        repo.addContribution(goal, BigDecimal("10"), day, "")
        assertNull(store.all(Table.TRANSACTIONS).single().str("budget_id"))
    }

    @Test
    fun withdrawalCannotExceedWhatIsSaved() {
        val goal = goal()
        repo.addContribution(goal, BigDecimal("50"), day, "")
        val saved = repo.snapshot().goals.single()
        assertTrue(repo.withdrawalAllowed(saved, BigDecimal("50")))
        assertFalse(repo.withdrawalAllowed(saved, BigDecimal("50.01")))
    }

    @Test
    fun deletingTheBookingTakesTheContributionAlong() {
        val goal = goal()
        repo.addContribution(goal, BigDecimal("20"), day, "")
        repo.deleteTransaction(store.all(Table.TRANSACTIONS).single().str("id")!!)
        assertEquals(0, store.all(Table.CONTRIBUTIONS).size)
    }

    @Test
    fun deletingTheGoalKeepsTheBookingsButUnlinksThem() {
        val goal = goal()
        repo.addContribution(goal, BigDecimal("20"), day, "")
        repo.deleteGoal(goal.id)
        assertEquals(0, store.all(Table.CONTRIBUTIONS).size)
        val tx = store.all(Table.TRANSACTIONS).single()
        assertNull(tx.str("savings_goal_id"))
        assertNull(tx.str("savings_contribution_id"))
    }

    /** 100 eingezahlt und später ausgezahlt; eine Fixkoste mit diesem Ziel hat einen älteren offenen Termin. */
    private fun withdrawnGoalWithOlderDue(): de.pasukistudio.elyrabudget.data.FixedCost {
        repo.ensureDefaultHousehold()
        household = repo.snapshot().households.single().id
        repo.saveFixedCost(null, household, null, "Miete", BigDecimal("100"), Frequency.MONTHLY, Schedule.FIXED_DAY, day, false, "")
        val cost = repo.snapshot().fixedCosts.single()
        repo.saveGoal(
            null, household, "Miete sparen", false, BigDecimal("600"), null, BigDecimal.ZERO, "banknote", "#34C759",
            false, day, Frequency.MONTHLY, Schedule.FIXED_DAY, cost.id, setFixedCost = true,
        )
        repo.addContribution(repo.snapshot().goals.single(), BigDecimal("100"), day.minusDays(3), "")
        repo.addContribution(repo.snapshot().goals.single(), BigDecimal("-100"), day.plusDays(3), "")
        return cost
    }

    @Test
    fun bookingAnOlderOccurrenceDoesNotMakeTheGoalNegative() {
        val cost = withdrawnGoalWithOlderDue()
        repo.bookFixedCostNow(cost, day)
        assertEquals(0, repo.snapshot().goals.single().saved.signum())
        assertNull(store.all(Table.TRANSACTIONS).single { it.str("fixed_cost_id") != null }.dec("savings_goal_covered_amount"))
    }

    @Test
    fun theDailyBudgetDoesNotCountOnMoneyAlreadyWithdrawn() {
        withdrawnGoalWithOlderDue()
        val month = java.time.YearMonth.from(day)
        val days = de.pasukistudio.elyrabudget.data.DayBudget.of(
            repo.snapshot(), setOf(household), month, BigDecimal("500"), day, ZoneId.of("Europe/Berlin"),
        )
        assertEquals(0, BigDecimal("100").compareTo(days.openFixed))
    }

    @Test
    fun theRecommendedRateReachesTheTarget() {
        repo.ensureDefaultHousehold()
        household = repo.snapshot().households.single().id
        val start = LocalDate.of(2026, 9, 5)
        val due = start.plusMonths(3)
        repo.saveFixedCost(null, household, null, "Versicherung", BigDecimal("100"), Frequency.YEARLY, Schedule.FIXED_DAY, due, false, "")
        val rate = de.pasukistudio.elyrabudget.ui.recommendedContribution(repo.snapshot().fixedCosts.single(), start)
        assertEquals(BigDecimal("33.34"), rate)
        repo.saveGoal(
            null, household, "Versicherung", false, BigDecimal("100"), null, rate, "banknote", "#34C759",
            true, start, Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        repo.processAutomaticBookings(start.plusMonths(6))
        val amounts = store.all(Table.CONTRIBUTIONS).sortedBy { it.str("occurrence_date") }.map { it.dec("amount")!!.setScale(2) }
        assertEquals(listOf(BigDecimal("33.34"), BigDecimal("33.34"), BigDecimal("33.32")), amounts)
    }

    @Test
    fun anExactRateStaysAsItIs() {
        repo.ensureDefaultHousehold()
        household = repo.snapshot().households.single().id
        repo.saveFixedCost(null, household, null, "Versicherung", BigDecimal("90"), Frequency.YEARLY, Schedule.FIXED_DAY, day.plusMonths(3), false, "")
        assertEquals(BigDecimal("30.00"), de.pasukistudio.elyrabudget.ui.recommendedContribution(repo.snapshot().fixedCosts.single(), day))
    }
}
