package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.ui.CaptureChoice
import de.pasukistudio.elyrabudget.ui.Editor
import de.pasukistudio.elyrabudget.ui.Icons2
import de.pasukistudio.elyrabudget.ui.MonthChoices
import de.pasukistudio.elyrabudget.ui.MonthSwipe
import de.pasukistudio.elyrabudget.ui.QuickAmounts
import de.pasukistudio.elyrabudget.ui.ShellTab
import de.pasukistudio.elyrabudget.ui.ShownPeriod
import de.pasukistudio.elyrabudget.ui.dayText
import java.time.LocalDate
import java.time.YearMonth
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Die Regeln des Gerüsts: gewählter Tag, Wischen, Monatswahl und das Blatt „Erfassen“. */
class ShellFrameTest {
    @After fun back() { TestTextSource.language = "de" }

    private val december = YearMonth.of(2026, 12)

    @Test fun anotherMonthDropsTheDay() {
        val period = ShownPeriod(december, LocalDate.of(2026, 12, 5))
        assertEquals(ShownPeriod(december.minusMonths(1)), period.withMonth(december.minusMonths(1)))
        assertEquals(period, period.withMonth(december))
    }

    @Test fun aDayBringsItsMonth() {
        val day = LocalDate.of(2026, 10, 31)
        assertEquals(ShownPeriod(YearMonth.of(2026, 10), day), ShownPeriod(december).withDay(day))
        assertEquals(ShownPeriod(december), ShownPeriod(december, LocalDate.of(2026, 12, 5)).withDay(null))
    }

    @Test fun onlyAClearSidewaysSwipeTurnsTheMonth() {
        assertEquals(-1, MonthSwipe.offset(80f, 0f))
        assertEquals(1, MonthSwipe.offset(-120f, 50f))
        assertNull(MonthSwipe.offset(79f, 0f))
        assertNull(MonthSwipe.offset(100f, 50f))
    }

    @Test fun monthChoices() {
        assertEquals(2016..2036, MonthChoices.years(december))
        assertEquals(
            listOf(YearMonth.of(2026, 11), december, YearMonth.of(2027, 1), YearMonth.of(2027, 2)),
            MonthChoices.strip(YearMonth.of(2027, 1)),
        )
    }

    @Test fun tilesOpenTheirEditor() {
        val day = LocalDate.of(2026, 12, 5)
        assertEquals(Editor.Transaction(null, "a", day = day), CaptureChoice.EXPENSE.editor("a", day))
        assertEquals(TransactionType.INCOME, (CaptureChoice.INCOME.editor("a") as Editor.Transaction).type)
        assertTrue((CaptureChoice.RESERVE.editor("a") as Editor.Saving).asReserve)
        assertEquals(Editor.Saving(null, "a"), CaptureChoice.SAVINGS_GOAL.editor("a", day))
    }

    @Test fun everySymbolExists() {
        for (symbol in CaptureChoice.entries.map { it.symbol } + ShellTab.entries.map { it.symbol }) assertNotNull(symbol, Icons2.find(symbol))
    }

    @Test fun quickAmountsAndDayInBothLanguages() {
        val today = LocalDate.of(2026, 12, 22)
        assertEquals("5\u00A0€", QuickAmounts.title(5, "EUR"))
        assertEquals("Samstag, 5. Dezember", dayText(LocalDate.of(2026, 12, 5), today))
        assertEquals("Freitag, 5. Dezember 2025", dayText(LocalDate.of(2025, 12, 5), today))
        TestTextSource.language = "en"
        assertEquals("£20", QuickAmounts.title(20, "GBP"))
        assertEquals("Friday, December 5, 2025", dayText(LocalDate.of(2025, 12, 5), today))
    }
}
