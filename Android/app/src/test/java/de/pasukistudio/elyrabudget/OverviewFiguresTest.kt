package de.pasukistudio.elyrabudget

import androidx.compose.ui.graphics.Color
import de.pasukistudio.elyrabudget.data.DemoData
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.ui.OverviewFigures
import de.pasukistudio.elyrabudget.ui.OverviewStart
import de.pasukistudio.elyrabudget.ui.Spending
import de.pasukistudio.elyrabudget.ui.limitedSpendings
import de.pasukistudio.elyrabudget.ui.percentText
import de.pasukistudio.elyrabudget.ui.statusHeadline
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Was die Karten der Übersicht zeigen, wie `OverviewView+Metrics` in iOS. */
class OverviewFiguresTest {
    @After fun back() { TestTextSource.language = "de" }

    private fun dec(value: String) = BigDecimal(value)

    @Test
    fun theStartCardGoesWithTheFirstBooking() {
        assertNull(OverviewStart.of(hasBookings = true, hasBudgets = false, hasPlans = false))
        assertEquals(OverviewStart(offersBudget = true, hidesEmptyCards = true), OverviewStart.of(false, hasBudgets = false, hasPlans = false))
        assertEquals(OverviewStart(offersBudget = true, hidesEmptyCards = false), OverviewStart.of(false, hasBudgets = false, hasPlans = true))
        assertEquals(OverviewStart(offersBudget = false, hidesEmptyCards = false), OverviewStart.of(false, hasBudgets = true, hasPlans = false))
    }

    @Test
    fun theHeadlineNeverHasASign() {
        fun check(limit: String, used: String, amount: String, caption: String) {
            val (value, text) = statusHeadline(dec(limit), dec(used))
            assertEquals(0, dec(amount).compareTo(value))
            assertEquals(caption, Texts.s(text))
        }
        check("0", "60.90", "60.90", "ausgegeben in diesem Monat")
        check("100", "60", "40", "noch verfügbar")
        check("100", "100", "0", "noch verfügbar")
        check("100", "130", "30", "über dem Monatsbudget")
    }

    @Test
    fun theSmallestSpendingsBecomeOneAndTheTotalStays() {
        val all = listOf("50", "30", "10", "5", "4").map { Spending(it, dec(it), Color.Red) }
        val shown = limitedSpendings(all, 4)
        assertEquals(listOf("50", "30", "10", "Weitere"), shown.map { it.name })
        assertEquals(dec("9"), shown.last().amount)
        assertEquals(all.take(4), limitedSpendings(all.take(4), 4))
    }

    @Test
    fun percentGoesOnAboveHundredAndFollowsTheLanguage() {
        assertEquals("130\u00a0%", percentText(1.3))
        TestTextSource.language = "en"
        assertEquals("130%", percentText(1.3))
    }

    @Test
    fun demoMonthShowsDueCostsFirstAndTheTightestBudgets() {
        val repo = Repository(MemoryStore())
        DemoData.populate(repo)
        val snapshot = repo.snapshot()
        val today = YearMonth.now().atDay(12)
        val area = snapshot.households.first { it.name == "Haushalt" }
        val pending = repo.pendingManualBookings(today)
        val figures = OverviewFigures(snapshot, area.id, "EUR", YearMonth.from(today), pending, today)
        assertEquals(pending.size, figures.dueFixedCosts.size)
        assertTrue(figures.dueFixedCosts.size >= 3)
        assertEquals(3, figures.fixedCostRows.size)
        assertTrue(figures.fixedCostRows.all { it.isDue })
        assertEquals("Wohnen", figures.tightestBudgets.first().name)
        assertEquals(3, figures.tightestBudgets.size)
        assertEquals(2, figures.nextGoals.size)
        assertNull(figures.start)

        // Ein anderer Monat kennt nichts Fälliges, sondern nur, was geplant ist.
        val next = OverviewFigures(snapshot, area.id, "EUR", YearMonth.from(today).plusMonths(1), pending, today)
        assertTrue(next.dueFixedCosts.isEmpty())
        assertTrue(next.fixedCostRows.isNotEmpty() && next.fixedCostRows.none { it.isDue })
        assertNull(next.perRemainingDay)

        // Gebucht ist nicht mehr fällig, und die ID kommt zurück.
        val first = figures.fixedCostRows.first()
        val id = repo.bookFixedCostNow(first.cost, first.date)
        assertEquals(first.date, repo.snapshot().transactions.first { it.id == id }.fixedCostOccurrence)
        assertEquals(pending.size - 1, repo.pendingManualBookings(today).size)
    }
}
