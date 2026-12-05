package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.ui.RoundUpSavings
import de.pasukistudio.elyrabudget.ui.StatisticsTexts
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Dieselben Fälle wie die iOS-Tests `ElyraBudgetTests+StatistikAufgerundet`. */
class RoundUpSavingsTest {
    private val december = YearMonth.of(2026, 12)

    private fun booking(amount: String, original: String?, home: String, year: Int, month: Int) = Tx(
        "t${amount}${original}${home}${month}", home, null, "Buchung", BigDecimal(amount),
        LocalDate.of(year, month, 10).atStartOfDay(ZoneId.systemDefault()).plusHours(12).toInstant(), "",
        TransactionType.EXPENSE, null, null, null, null, null, roundUpOriginal = original?.let(::BigDecimal),
    )

    private fun same(expected: String, actual: BigDecimal) = assertEquals(0, BigDecimal(expected).compareTo(actual))

    @Test
    fun addsTheDifferencesOfTheMonthAndIgnoresUnroundedBookings() {
        val all = listOf(
            booking("5", "4.3", "h", 2026, 12),
            booking("13", "12.3", "h", 2026, 12),
            booking("8", null, "h", 2026, 12),
            booking("3", "2.5", "h", 2026, 11),
        )
        val savings = RoundUpSavings.of(all, december, "h")
        same("1.4", savings.month)
        same("1.9", savings.total)
        assertTrue(savings.hasRoundedUp)
    }

    @Test
    fun countsPerAreaOrAllWhenNoneIsChosen() {
        val all = listOf(booking("5", "4.3", "home", 2026, 12), booking("10", "9.2", "trip", 2026, 12))
        same("0.7", RoundUpSavings.of(all, december, "home").month)
        same("0.8", RoundUpSavings.of(all, december, "trip").month)
        same("1.5", RoundUpSavings.of(all, december, null).month)
    }

    @Test
    fun isHiddenForAnAreaThatNeverRounded() {
        val all = listOf(booking("5", "4.3", "trip", 2026, 12), booking("8", null, "home", 2026, 12))
        val savings = RoundUpSavings.of(all, december, "home")
        assertFalse(savings.hasRoundedUp)
        same("0", savings.month)
        same("0", savings.total)
    }

    @Test
    fun aMonthWithoutRoundingStillShowsTheTotal() {
        val savings = RoundUpSavings.of(listOf(booking("5", "4.3", "h", 2026, 10)), december, "h")
        same("0", savings.month)
        same("0.7", savings.total)
        assertTrue(savings.hasRoundedUp)
    }

    @Test
    fun footnoteAndDetailUseTheIosWording() {
        assertEquals(StatisticsTexts.FOOTNOTE, StatisticsTexts.footnote(false))
        assertEquals(
            StatisticsTexts.FOOTNOTE + " Aufgerundet: Summe der Rundungsdifferenzen deiner Buchungen, nicht der Stand der Rücklage.",
            StatisticsTexts.footnote(true),
        )
        assertEquals("Seit Beginn: 0,70 €", StatisticsTexts.roundUpSince("0,70 €"))
    }
}
