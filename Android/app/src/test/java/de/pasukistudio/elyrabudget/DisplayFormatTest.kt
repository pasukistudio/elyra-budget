package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.ui.amountText
import de.pasukistudio.elyrabudget.ui.normalizeAmountInput
import de.pasukistudio.elyrabudget.ui.percentOf
import de.pasukistudio.elyrabudget.ui.usedPercent
import java.math.BigDecimal
import org.junit.Assert.assertEquals
import org.junit.Test

class DisplayFormatTest {
    @Test
    fun editorAmountAlwaysShowsTwoDecimals() {
        assertEquals("48,60", amountText(BigDecimal("48.6")))
        assertEquals("500,00", amountText(BigDecimal("500")))
        assertEquals("4,30", amountText(BigDecimal("4.30")))
        assertEquals("1000,01", amountText(BigDecimal("1000.005")))
    }

    @Test
    fun aDotCountsAsTheDecimalComma() {
        assertEquals("4,30", normalizeAmountInput("4.30"))
        assertEquals("12,", normalizeAmountInput("12."))
        assertEquals("7", normalizeAmountInput("7"))
    }

    @Test
    fun statisticsPercentIsRoundedNotCut() {
        // 52,90 von 60,90 sind 86,9 %.
        assertEquals(87, percentOf(52.90, 60.90))
        assertEquals(13, percentOf(8.0, 60.90))
        assertEquals(0, percentOf(5.0, 0.0))
    }

    @Test
    fun usedPercentStaysBetweenZeroAndHundred() {
        assertEquals(50, usedPercent(BigDecimal("50"), BigDecimal("100")))
        assertEquals(100, usedPercent(BigDecimal("150"), BigDecimal("100")))
        assertEquals(0, usedPercent(BigDecimal("-20"), BigDecimal("100")))
        assertEquals(0, usedPercent(BigDecimal("20"), BigDecimal.ZERO))
    }
}
