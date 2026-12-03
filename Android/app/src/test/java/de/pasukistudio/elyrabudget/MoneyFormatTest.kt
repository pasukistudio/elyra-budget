package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.ui.money
import de.pasukistudio.elyrabudget.ui.setCurrency
import org.junit.Assert.assertEquals
import org.junit.Test
import java.math.BigDecimal

class MoneyFormatTest {
    private fun norm(text: String) = text.replace(' ', ' ')

    @Test
    fun euroUsesGermanSeparators() {
        setCurrency("EUR")
        assertEquals("1.800,00 €", norm(money(BigDecimal("1800"))))
        assertEquals("0,00 €", norm(money(BigDecimal.ZERO)))
        assertEquals("1.234.567,89 €", norm(money(BigDecimal("1234567.89"))))
        assertEquals("-12,50 €", norm(money(BigDecimal("-12.5"))))
    }

    @Test
    fun otherCurrenciesKeepGermanSeparators() {
        setCurrency("USD")
        assertEquals("1.800,00 $", norm(money(BigDecimal("1800"))))
        setCurrency("CHF")
        assertEquals("1.800,00 CHF", norm(money(BigDecimal("1800"))))
        setCurrency("EUR")
    }
}
