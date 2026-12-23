package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.F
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
import org.junit.Test

/** Sparpläne laufen vor den Fixkosten, und die Deckung rechnet mit dem aktuellen Sparstand (wie iOS). */
class FixedCostBookingOrderTest {
    @Test
    fun savingsPlanBooksBeforeTheFixedCostItCovers() {
        val store = MemoryStore()
        val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        val household = repo.snapshot().households.single().id
        val start = LocalDate.of(2026, 9, 1)
        repo.saveFixedCost(null, household, null, "Miete", BigDecimal("50"), Frequency.MONTHLY, Schedule.FIXED_DAY, start, true, "")
        val cost = repo.snapshot().fixedCosts.single()
        repo.saveGoal(
            null, household, "Miete sparen", false, BigDecimal("600"), null, BigDecimal("50"), "banknote", "#34C759",
            false, start, Frequency.MONTHLY, Schedule.FIXED_DAY, cost.id, setFixedCost = true,
        )
        val goalRow = store.all(Table.SAVINGS_GOALS).single()
        store.put(Table.SAVINGS_GOALS, goalRow + ("automatic_booking" to F.b(true)))
        repo.processAutomaticBookings(LocalDate.of(2026, 11, 30))
        val covered = store.all(Table.TRANSACTIONS).filter { it.str("fixed_cost_id") != null }
            .sortedBy { it.str("fixed_cost_occurrence_date") }.map { it.dec("savings_goal_covered_amount")?.toInt() }
        // Jeden Monat wird erst 50 gespart, dann die Miete daraus gedeckt: der Stand wird nie negativ.
        assertEquals(listOf(50, 50, 50), covered)
        assertEquals(0, BigDecimal.ZERO.compareTo(repo.snapshot().goals.single().saved))
    }

    /** Die Deckung in einem Lauf der Automatik streicht keine Sparrate, die erst danach fällig war (#554). */
    @Test
    fun coveringDuringTheAutomationKeepsTheLaterRate() {
        val store = MemoryStore()
        val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        val household = repo.snapshot().households.single().id
        val first = LocalDate.now(ZoneId.of("Europe/Berlin")).minusMonths(1).withDayOfMonth(1)
        repo.saveFixedCost(null, household, null, "Miete", BigDecimal("100"), Frequency.MONTHLY, Schedule.FIXED_DAY, first, true, "")
        val cost = repo.snapshot().fixedCosts.single()
        repo.saveGoal(
            null, household, "Miete sparen", false, BigDecimal("100"), null, BigDecimal("20"), "banknote", "#34C759",
            false, first, Frequency.MONTHLY, Schedule.FIXED_DAY, cost.id, setFixedCost = true,
        )
        val goal = repo.snapshot().goals.single()
        repo.addContribution(goal, BigDecimal("100"), first.minusDays(1), "", booking = false)
        val row = store.all(Table.SAVINGS_GOALS).single()
        // Der Plan spart seit dem Vormonat jeweils am 15.; bis zum 1. war das Ziel voll.
        store.put(Table.SAVINGS_GOALS, row + ("automatic_booking" to F.b(true)) + ("anchor_date" to F.day(first.plusDays(14))) + ("day_of_month" to F.i(15)))
        repo.processAutomaticBookings(first.plusDays(20))
        repo.processAutomaticBookings(first.plusDays(20))
        assertEquals(0, BigDecimal("20").compareTo(repo.snapshot().goals.single().saved))
    }
}
