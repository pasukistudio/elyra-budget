package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.ui.amountText
import de.pasukistudio.elyrabudget.ui.day
import de.pasukistudio.elyrabudget.ui.monthTitle
import de.pasukistudio.elyrabudget.ui.normalizeAmountInput
import de.pasukistudio.elyrabudget.ui.plain
import de.pasukistudio.elyrabudget.ui.shortDay
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test

/** Datum, Monat und Dezimalzeichen des Rahmens folgen der Sprache der App. */
class ShellTextsTest {
    @After fun back() { TestTextSource.language = "de" }

    @Test fun germanFormats() {
        assertEquals("7. März 2027", day(LocalDate.of(2027, 3, 7)))
        assertEquals("März 2027", monthTitle(YearMonth.of(2027, 3)))
        assertEquals("12,5", plain(BigDecimal("12.50")))
        assertEquals("4,30", amountText(BigDecimal("4.3")))
        assertEquals("4,30", normalizeAmountInput("4.30"))
    }

    @Test fun englishFormats() {
        TestTextSource.language = "en"
        assertEquals("Mar 7, 2027", day(LocalDate.of(2027, 3, 7)))
        assertEquals("March 2027", monthTitle(YearMonth.of(2027, 3)))
        assertEquals("Mar 7", shortDay(LocalDate.of(2027, 3, 7)))
        assertEquals("12.5", plain(BigDecimal("12.50")))
        assertEquals("4.30", amountText(BigDecimal("4.3")))
        assertEquals("4.30", normalizeAmountInput("4,30"))
    }

    @Test fun shellTextsExistInBothLanguages() {
        assertEquals("Heute", Texts.s(R.string.shell_today))
        assertEquals("Verfügbar 5 €", Texts.s(R.string.shell_available_amount, "5 €"))
        TestTextSource.language = "en"
        assertEquals("Today", Texts.s(R.string.shell_today))
        assertEquals("Available $5", Texts.s(R.string.shell_available_amount, "$5"))
    }
}
