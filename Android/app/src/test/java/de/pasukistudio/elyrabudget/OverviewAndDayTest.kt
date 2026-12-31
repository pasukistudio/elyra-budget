package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AnalyticsMonth
import de.pasukistudio.elyrabudget.data.AnalyticsSummary
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.DayBudget
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.LastUsedBudget
import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
import de.pasukistudio.elyrabudget.data.OverviewCard
import de.pasukistudio.elyrabudget.data.OverviewCardLayout
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.notify.NotificationPermission
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Kartenlayout, Monatsreihe, Tagesregeln und kleine Regeln, wie in iOS. */
class OverviewAndDayTest {
    private fun dec(value: Int) = BigDecimal(value)

    // Karten (`OverviewCardLayoutTests`)

    @Test
    fun nothingOrBrokenDataIsTheStandard() {
        for (stored in listOf(null, "", "kaputt", "{\"order\":[]}")) assertEquals(OverviewCardLayout.STANDARD, OverviewCardLayout.parse(stored))
        assertEquals(OverviewCard.entries.toList(), OverviewCardLayout.STANDARD.visibleCards)
    }

    @Test
    fun theJsonIsTheOneOfIos() {
        val layout = OverviewCardLayout.STANDARD.moved(5, 0).withVisible(OverviewCard.BUDGETS, false)
        assertEquals(
            """{"order":["savings","status","fixedCosts","budgets","distribution","recent","statistics"],"hidden":["budgets"]}""",
            layout.json,
        )
        assertEquals(layout, OverviewCardLayout.parse(layout.json))
        assertFalse(OverviewCard.BUDGETS in layout.visibleCards)
        assertEquals(OverviewCardLayout.STANDARD, layout.moved(0, 5).withVisible(OverviewCard.BUDGETS, true))
    }

    @Test
    fun unknownCardsAreDroppedAndNewOnesFollowTheirPredecessor() {
        val layout = OverviewCardLayout.parse("""{"order":["savings","later","status","status","recent"],"hidden":["later","recent"]}""")
        assertEquals(
            listOf("savings", "statistics", "status", "fixedCosts", "budgets", "distribution", "recent"), layout.order.map { it.raw },
        )
        assertEquals(setOf(OverviewCard.RECENT), layout.hidden)
        assertEquals(OverviewCard.STATUS, OverviewCardLayout.parse("""{"order":["savings","fixedCosts"],"hidden":[]}""").order.first())
    }

    // Monatsreihe

    private fun tx(date: String, amount: Int, type: TransactionType = TransactionType.EXPENSE, budget: String? = null) =
        Tx("t$date$type", "h", budget, "x", dec(amount), Instant.parse(date), "", type, null, null, null, null, null)

    @Test
    fun theSeriesHasFourMonthsAcrossTheYear() {
        val zone = ZoneId.of("Europe/Berlin")
        val rows = listOf(
            tx("2025-10-10T10:00:00Z", 99),
            // In Berlin schon Dezember.
            tx("2025-11-30T23:30:00Z", 40),
            tx("2026-02-01T10:00:00Z", 2000, TransactionType.INCOME),
            tx("2026-02-02T10:00:00Z", 50),
            tx("2026-02-03T10:00:00Z", 20, TransactionType.REFUND),
        )
        val series = AnalyticsMonth.history(Snapshot(transactions = rows), rows, YearMonth.of(2026, 2), zone = zone)
        assertEquals(listOf("2025-11", "2025-12", "2026-01", "2026-02"), series.map { it.month.toString() })
        assertEquals(listOf(0, 40, 0, 30), series.map { it.spent.toInt() })
        assertEquals(listOf(0, 0, 0, 2000), series.map { it.income.toInt() })
        assertTrue(AnalyticsMonth.hasSpending(series))
        assertFalse(AnalyticsMonth.hasSpending(series.take(1)))
    }

    @Test
    fun theSummaryKnowsWhatIsLeftAndTheLookOfABudget() {
        val budget = Budget("b", "h", "Essen", "cart.fill", "#FF9500", dec(0), true, 0, false)
        val rows = listOf(tx("2026-02-01T10:00:00Z", 100, TransactionType.INCOME), tx("2026-02-02T10:00:00Z", 130, budget = "b"), tx("2026-02-03T10:00:00Z", 5))
        val summary = AnalyticsSummary.of(Snapshot(budgets = listOf(budget), transactions = rows), rows)
        assertEquals(-35, summary.leftOver.toInt())
        assertEquals(listOf("#FF9500" to "cart.fill", null to null), summary.categories.map { it.colorHex to it.iconName })
    }

    // Tag

    @Test
    fun theStatusAndRingOfADay() {
        fun status(variable: Int, allowance: Int, limit: Int = 100) = DayBudget.status(dec(variable), dec(allowance), dec(limit), 70, 100)
        assertEquals(MonthlyBudgetStatus.NO_LIMIT, status(5, 0, 0))
        assertEquals(MonthlyBudgetStatus.GREEN, status(0, 0))
        assertEquals(MonthlyBudgetStatus.EXCEEDED, status(1, 0))
        assertEquals(MonthlyBudgetStatus.ORANGE, status(8, 10))
        assertEquals(DayBudget.Ring(2.0, null), DayBudget.Ring.of(dec(20), dec(10)))
        assertEquals(DayBudget.Ring(2.1, dec(11)), DayBudget.Ring.of(dec(21), dec(10)))
        assertEquals(DayBudget.Ring(1.0, dec(3)), DayBudget.Ring.of(dec(3), dec(0)))
        assertEquals(DayBudget.Ring(0.0, null), DayBudget.Ring.of(dec(-3), dec(10)))
    }

    @Test
    fun aNewBookingFallsIntoTheMonthShown() {
        val today = LocalDate.of(2026, 12, 10)
        assertEquals(today, DayBudget.bookingDate(YearMonth.of(2026, 12), today))
        assertEquals(LocalDate.of(2026, 11, 30), DayBudget.bookingDate(YearMonth.of(2026, 11), today))
        assertEquals(LocalDate.of(2027, 1, 1), DayBudget.bookingDate(YearMonth.of(2027, 1), today))
    }

    // Kleine Regeln

    @Test
    fun theNextDueDateLeavesOutSkippedAndNotYetEffectiveOnes() {
        val start = LocalDate.of(2026, 1, 5)
        val cost = FixedCost("c", "h", null, "x", dec(10), Frequency.MONTHLY, Schedule.FIXED_DAY, start, null, 5, false, false, null, "", "2026-02-05")
        assertEquals(LocalDate.of(2026, 3, 5), cost.nextDueDate(LocalDate.of(2026, 1, 6)))
        assertEquals(LocalDate.of(2026, 6, 5), cost.copy(effectiveDate = LocalDate.of(2026, 5, 20)).nextDueDate(LocalDate.of(2026, 1, 6)))
    }

    @Test
    fun theLastBudgetIsProposedOnlyWhileItIsActiveInTheArea() {
        val budget = Budget("b", "h", "Essen", "cart.fill", "#FF9500", dec(0), true, 0, false)
        assertEquals(budget, LastUsedBudget.proposal("b", "h", listOf(budget)))
        assertNull(LastUsedBudget.proposal("b", "anderer", listOf(budget)))
        assertNull(LastUsedBudget.proposal("b", "h", listOf(budget.copy(isArchived = true))))
        assertNull(LastUsedBudget.proposal(null, "h", listOf(budget)))
    }

    @Test
    fun savingABudgetWithALimitAsksForNotificationsOnce() {
        fun asks(on: Boolean, limit: Int, permission: NotificationPermission) = NotificationPermission.asksAfterSavingBudget(on, dec(limit), permission)
        assertTrue(asks(true, 100, NotificationPermission.NOT_ASKED))
        assertFalse(asks(false, 100, NotificationPermission.NOT_ASKED))
        assertFalse(asks(true, 0, NotificationPermission.NOT_ASKED))
        assertFalse(asks(true, 100, NotificationPermission.DENIED))
        assertFalse(asks(true, 100, NotificationPermission.ALLOWED))
    }
}
