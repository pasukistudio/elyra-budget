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
}
