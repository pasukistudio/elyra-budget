package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Contribution
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.notify.SavingsForecast
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId

class SavingsForecastTest {
    private val zone = ZoneId.systemDefault()
    private val today = LocalDate.of(2026, 12, 2)

    private fun contribution(amount: Int, day: LocalDate) =
        Contribution("c$amount$day", "h", "g", BigDecimal(amount), day.atTime(10, 0).atZone(zone).toInstant(), "", false)

    private fun goal(
        target: Int? = 1000, targetDate: LocalDate? = null, contributions: List<Contribution> = emptyList(),
        automatic: Boolean = false, amount: Int = 0, frequency: Frequency = Frequency.MONTHLY,
    ) = Goal(
        "g", "h", null, null, "Ziel", false, target?.let { BigDecimal(it) }, targetDate, BigDecimal(amount), automatic,
        frequency, LocalDate.of(2026, 1, 1), "banknote", "#34C759", 0, false, contributions,
    )

    @Test fun noTarget() {
        val f = SavingsForecast.calculate(goal(target = null), today)
        assertNull(f.isOnTrack)
        assertEquals("Für dieses Sparziel ist kein Zielbetrag festgelegt.", f.explanation)
    }

    @Test fun reached() {
        val f = SavingsForecast.calculate(goal(target = 100, contributions = listOf(contribution(100, today))), today)
        assertEquals(true, f.isOnTrack)
        assertEquals("Dieses Sparziel ist erreicht.", f.explanation)
        assertEquals(0, f.requiredMonthlyAmount!!.signum())
    }

    @Test fun rateFromContributionMonths() {
        val c = listOf(contribution(100, LocalDate.of(2026, 10, 5)), contribution(100, LocalDate.of(2026, 10, 20)), contribution(100, LocalDate.of(2026, 11, 1)))
        val f = SavingsForecast.calculate(goal(contributions = c), today)
        assertEquals(0, BigDecimal(150).compareTo(f.monthlyRate))
        // Offen 700, Rate 150: 5 Monate ab Dezember.
        assertEquals(LocalDate.of(2027, 5, 1), f.estimatedCompletionDate)
        assertNull(f.isOnTrack)
    }

    @Test fun futureContributionsDoNotCount() {
        val f = SavingsForecast.calculate(goal(contributions = listOf(contribution(100, LocalDate.of(2027, 1, 1)))), today)
        assertNull(f.monthlyRate)
        assertEquals("Noch nicht genug Einzahlungen für eine verlässliche Prognose.", f.explanation)
    }

    @Test fun automaticRateByFrequency() {
        fun rate(frequency: Frequency) = SavingsForecast.calculate(goal(automatic = true, amount = 120, frequency = frequency), today).monthlyRate!!
        assertEquals(0, BigDecimal(120).compareTo(rate(Frequency.MONTHLY)))
        assertEquals(0, BigDecimal(40).compareTo(rate(Frequency.QUARTERLY)))
        assertEquals(0, BigDecimal(20).compareTo(rate(Frequency.HALF_YEARLY)))
        assertEquals(0, BigDecimal(10).compareTo(rate(Frequency.YEARLY)))
        assertEquals(0, BigDecimal(520).compareTo(rate(Frequency.WEEKLY)))
        assertEquals(0, BigDecimal(3650).compareTo(rate(Frequency.DAILY)))
    }

    @Test fun onTrackAndOffTrack() {
        val c = listOf(contribution(100, LocalDate.of(2026, 11, 1)))
        val off = SavingsForecast.calculate(goal(targetDate = LocalDate.of(2027, 3, 31), contributions = c), today)
        assertEquals(false, off.isOnTrack)
        assertEquals("Der aktuelle Sparbetrag reicht voraussichtlich nicht bis zum Zieldatum.", off.explanation)
        val on = SavingsForecast.calculate(goal(targetDate = LocalDate.of(2030, 1, 1), contributions = c), today)
        assertEquals(true, on.isOnTrack)
        assertNull(on.explanation)
    }

    @Test fun requiredMonthlyAmountIsRoundedAndAtLeastOneMonth() {
        // 900 offen, Dezember bis März = 3 Monate.
        val f = SavingsForecast.calculate(goal(targetDate = LocalDate.of(2027, 3, 15), contributions = listOf(contribution(100, today))), today)
        assertEquals(BigDecimal("300.00"), f.requiredMonthlyAmount)
        val same = SavingsForecast.calculate(goal(targetDate = LocalDate.of(2026, 12, 31)), today)
        assertEquals(BigDecimal("1000.00"), same.requiredMonthlyAmount)
        val thirds = SavingsForecast.calculate(goal(target = 100, targetDate = LocalDate.of(2027, 3, 15)), today)
        assertEquals(BigDecimal("33.33"), thirds.requiredMonthlyAmount)
    }

    @Test fun pastTargetDate() {
        val c = listOf(contribution(100, LocalDate.of(2026, 11, 1)))
        val f = SavingsForecast.calculate(goal(targetDate = LocalDate.of(2026, 6, 1), contributions = c), today)
        assertEquals(false, f.isOnTrack)
        assertEquals("Das Zieldatum ist bereits überschritten.", f.explanation)
        assertTrue(f.estimatedCompletionDate!! > LocalDate.of(2026, 6, 1))
    }
}
