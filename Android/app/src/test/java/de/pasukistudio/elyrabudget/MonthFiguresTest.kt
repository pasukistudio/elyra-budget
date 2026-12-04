package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AnalyticsSummary
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.BudgetMonthFigures
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.TransactionType
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Dieselben Fälle wie die iOS-Tests G4 bis G8 und Befund 4 (`ElyraBudgetTests+UebersichtBelegeBefunde`). */
class MonthFiguresTest {
    private val march = YearMonth.of(2026, 3)
    private val day = LocalDate.of(2026, 3, 10).atStartOfDay(ZoneId.of("UTC")).toInstant()

    private fun dec(value: Int) = BigDecimal(value)
    private fun same(message: String, expected: Int, actual: BigDecimal?) = assertEquals(message, 0, dec(expected).compareTo(actual))
    private fun household(id: String, name: String, standard: Int = 0) =
        Household(id, name, "house.fill", "#000000", 0, false, dec(standard), 70, 100)
    private fun budget(id: String, home: String, name: String, limit: Int = 0, fixed: Boolean = true, archived: Boolean = false) =
        Budget(id, home, name, "cart.fill", "#FF9500", dec(limit), fixed, 0, archived)
    private fun tx(
        id: String, home: String, budget: String?, amount: Int, type: TransactionType = TransactionType.EXPENSE,
        fixed: Boolean = false, covered: Int? = null,
    ) = Tx(
        id, home, budget, id, dec(amount), day, "", type, if (fixed) "fix" else null, null, null,
        covered?.let(::dec), null,
    )

    // G4
    @Test
    fun statisticsCountLikeTheOverview() {
        val home = household("h", "Haushalt")
        val work = household("w", "Arbeit")
        val food = budget("b1", "h", "Essen")
        val otherFood = budget("b2", "w", "Essen")
        val rent = budget("b3", "h", "Wohnen", fixed = false)
        val all = listOf(
            tx("lunch", "h", "b1", 30),
            tx("canteen", "w", "b2", 10),
            tx("refund", "h", "b1", 5, TransactionType.REFUND),
            tx("fixed", "h", "b3", 800, fixed = true),
            tx("covered", "h", null, 100, covered = 60),
            tx("salary", "h", null, 2000, TransactionType.INCOME),
        )
        val snapshot = Snapshot(households = listOf(home, work), budgets = listOf(food, otherFood, rent), transactions = all)
        val summary = AnalyticsSummary.of(snapshot, all)
        assertEquals(snapshot.used(null, march), summary.spent)
        assertEquals(dec(75), summary.spent)
        assertEquals(dec(2000), summary.income)
        assertEquals(dec(5), summary.refunds)
        assertEquals(summary.spent, summary.categories.fold(BigDecimal.ZERO) { s, c -> s + c.amount })
        assertEquals(setOf("Essen (Haushalt)", "Essen (Arbeit)", "Ohne Budget"), summary.categories.map { it.name }.toSet())
        assertFalse(summary.categories.any { it.name.startsWith("Wohnen") })
    }

    // G5
    @Test
    fun budgetFiguresAddUp() {
        val budget = budget("b", "h", "Wohnen", limit = 500, fixed = false)
        val rows = listOf(
            tx("rent", "h", "b", 400, fixed = true),
            tx("lamp", "h", "b", 50),
            tx("back", "h", "b", 20, TransactionType.REFUND),
            tx("paint", "h", "b", 30, covered = 10),
        )
        val figures = BudgetMonthFigures.of(budget, rows)
        assertEquals(dec(70), figures.countedExpenses)
        assertEquals(dec(20), figures.refunds)
        assertEquals(dec(50), figures.occupied)
        assertEquals(dec(410), figures.notCounted)
        assertEquals(figures.occupied, rows.fold(BigDecimal.ZERO) { s, t -> s + Snapshot(budgets = listOf(budget)).impact(t) })
    }

    // G6: Android kennt das Archivierungsdatum nicht, es zählt nur der Monat mit eigenen Buchungen.
    @Test
    fun archivedBudgetKeepsCountingInMonthsWithBookings() {
        val home = household("h", "Haushalt")
        val trip = budget("b", "h", "Reise", limit = 300, archived = true)
        val july = tx("hotel", "h", "b", 120).copy(bookedAt = LocalDate.of(2026, 7, 10).atStartOfDay(ZoneId.of("UTC")).toInstant())
        val snapshot = Snapshot(households = listOf(home), budgets = listOf(trip), transactions = listOf(july))
        assertEquals(dec(300), snapshot.effectiveMonthlyBudget(home, YearMonth.of(2026, 7)))
        assertEquals(dec(0), snapshot.effectiveMonthlyBudget(home, YearMonth.of(2026, 5)))
        val restored = snapshot.copy(budgets = listOf(trip.copy(isArchived = false)))
        assertEquals(dec(300), restored.effectiveMonthlyBudget(home, YearMonth.of(2026, 5)))
    }

    // G7
    @Test
    fun monthValueStaysInItsMonthInEveryTimeZone() {
        for (zone in listOf("Pacific/Honolulu", "America/New_York", "Europe/London", "Europe/Berlin", "Asia/Tokyo", "Pacific/Kiritimati")) {
            val store = MemoryStore()
            val repo = Repository(store) { ZoneId.of(zone) }
            val id = repo.saveHousehold(null, "Haushalt", "house.fill", "#000000", dec(1000))
            repo.setMonthlyBudget(id, YearMonth.of(2026, 12), dec(1400))
            val snapshot = repo.snapshot()
            val home = snapshot.households.single { it.id == id }
            same(zone, 1400, snapshot.monthlyBudget(home, YearMonth.of(2026, 12)))
            same(zone, 1000, snapshot.monthlyBudget(home, YearMonth.of(2026, 11)))
        }
    }

    // G8
    @Test
    fun savingTheStandardAmountDoesNotFreezeTheMonth() {
        val store = MemoryStore()
        val repo = Repository(store)
        val id = repo.saveHousehold(null, "Haushalt", "house.fill", "#000000", dec(1000))
        val month = YearMonth.of(2026, 12)

        repo.setMonthlyBudget(id, month, dec(1000))
        assertTrue(store.all(Table.ALLOCATIONS).isEmpty())

        repo.setMonthlyBudget(id, month, dec(1200))
        same("Monatswert", 1200, repo.snapshot().allocations[id to month])

        repo.setMonthlyBudget(id, month, dec(1000))
        assertNull(repo.snapshot().allocations[id to month])
        repo.saveHousehold(repo.snapshot().households.single(), "Haushalt", "house.fill", "#000000", dec(1100))
        val snapshot = repo.snapshot()
        same("Standard", 1100, snapshot.monthlyBudget(snapshot.households.single(), month))
    }

    // Befund 4
    @Test
    fun monthStatusHandlesNoLimitExactLimitAndSwappedThresholds() {
        fun status(used: Int, limit: Int, green: Double = 0.7, orange: Double = 1.0) =
            MonthlyBudgetStatus.resolve(dec(used), dec(limit), green, orange)
        assertEquals(MonthlyBudgetStatus.NO_LIMIT, status(50, 0))
        assertEquals(MonthlyBudgetStatus.GREEN, status(69, 100))
        assertEquals(MonthlyBudgetStatus.ORANGE, status(70, 100, 0.7, 0.9))
        assertEquals(MonthlyBudgetStatus.WARNING, status(95, 100, 0.7, 0.9))
        assertEquals(MonthlyBudgetStatus.EXHAUSTED, status(100, 100))
        assertEquals(MonthlyBudgetStatus.EXCEEDED, status(101, 100))
        // Vertauschte Schwellen (z. B. nach einem Abgleich) bringen nichts zum Absturz.
        assertEquals(MonthlyBudgetStatus.WARNING, status(95, 100, 0.9, 0.5))
        assertEquals(MonthlyBudgetStatus.WARNING, status(10, 100, -1.0, -2.0))
    }
}
