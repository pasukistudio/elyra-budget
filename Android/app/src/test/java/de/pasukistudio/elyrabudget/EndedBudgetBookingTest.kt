package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Installment
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.Tx
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Auf ein beendetes Budget bucht nichts mehr von selbst (iOS `Budget.ifActive`); der Bereich bleibt. */
class EndedBudgetBookingTest {
    private val zone = ZoneId.of("Europe/Berlin")
    private val today = LocalDate.now(zone)
    private val store = MemoryStore()
    private val repo = Repository(store) { zone }
    private val household = repo.saveHousehold(null, "Haushalt", "house.fill", "#34C759", BigDecimal.ZERO)
    private val budget: String

    init {
        repo.saveBudget(null, household, "Wohnen", "house.fill", "#FF9500", BigDecimal("900"), true)
        budget = repo.snapshot().budgets.single().id
    }

    private fun booked(): Tx = repo.snapshot().transactions.single().also { assertEquals(household, it.householdId) }

    private fun cost(automatic: Boolean, installment: Installment? = null) = repo.saveFixedCost(
        null, household, budget, "Miete", BigDecimal("100"), Frequency.MONTHLY, Schedule.FIXED_DAY, today, automatic, "",
        installment = installment,
    )

    private fun goal() {
        repo.saveGoal(
            null, household, "Urlaub", false, BigDecimal("600"), null, BigDecimal("50"), "airplane", "#34C759",
            false, today, Frequency.MONTHLY, Schedule.FIXED_DAY, budgetId = budget, setBudget = true,
        )
        store.put(Table.SAVINGS_GOALS, store.all(Table.SAVINGS_GOALS).single() + ("automatic_booking" to F.b(true)))
    }

    @Test
    fun anAutomaticFixedCost() {
        cost(automatic = true)
        repo.archiveBudget(budget, true)
        repo.processAutomaticBookings()
        assertNull(booked().budgetId)
    }

    @Test
    fun aFixedCostBookedByHand() {
        cost(automatic = false)
        repo.archiveBudget(budget, true)
        repo.bookFixedCostNow(repo.snapshot().fixedCosts.single(), today)
        assertNull(booked().budgetId)
    }

    @Test
    fun anAutomaticInstallment() {
        cost(automatic = true, Installment(BigDecimal("300"), BigDecimal.ZERO, 0))
        repo.archiveBudget(budget, true)
        repo.processAutomaticBookings()
        assertNull(booked().budgetId)
    }

    @Test
    fun aSpecialPayment() {
        cost(automatic = false, Installment(BigDecimal("300"), BigDecimal.ZERO, 0))
        repo.archiveBudget(budget, true)
        repo.addSpecialPayment(repo.snapshot().fixedCosts.single().id, BigDecimal("40"), today)
        assertNull(booked().budgetId)
    }

    @Test
    fun aSavingsPlan() {
        goal()
        repo.archiveBudget(budget, true)
        repo.processAutomaticBookings()
        assertNull(booked().budgetId)
    }

    @Test
    fun anActiveBudgetKeepsItsBookings() {
        cost(automatic = true)
        goal()
        repo.processAutomaticBookings()
        assertEquals(listOf(budget, budget), repo.snapshot().transactions.map { it.budgetId })
    }

    /** Was noch offen ist, zählt im Tagesbudget so viel wie nach dem Buchen, auch ohne Anrechnung am beendeten Budget. */
    @Test
    fun anOpenFixedCostOfAnEndedBudgetAlreadyCounts() {
        repo.saveBudget(repo.snapshot().budgets.single(), household, "Wohnen", "house.fill", "#FF9500", BigDecimal("900"), false)
        cost(automatic = false)
        repo.archiveBudget(budget, true)
        fun day() = de.pasukistudio.elyrabudget.data.DayBudget.of(
            repo.snapshot(), setOf(household), java.time.YearMonth.from(today), BigDecimal("900"), today, zone,
        )
        assertEquals(0, BigDecimal("100").compareTo(day().openFixed))
        repo.bookFixedCostNow(repo.snapshot().fixedCosts.single(), today)
        assertEquals(0, BigDecimal("100").compareTo(day().bookedFixed))
    }
}
