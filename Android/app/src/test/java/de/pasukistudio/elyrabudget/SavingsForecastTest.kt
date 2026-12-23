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
        // Offen 700, Rate 150: 5 Sparmonate. Im Dezember ist noch nichts eingezahlt, er zählt mit: Dezember bis April.
        assertEquals(LocalDate.of(2027, 4, 1), f.estimatedCompletionDate)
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
        // Aufgerundet: Dreimal 33,33 ergäbe nur 99,99.
        assertEquals(BigDecimal("33.34"), thirds.requiredMonthlyAmount)
    }

    @Test fun pastTargetDate() {
        val c = listOf(contribution(100, LocalDate.of(2026, 11, 1)))
        val f = SavingsForecast.calculate(goal(targetDate = LocalDate.of(2026, 6, 1), contributions = c), today)
        assertEquals(false, f.isOnTrack)
        assertEquals("Das Zieldatum ist bereits überschritten.", f.explanation)
        assertTrue(f.estimatedCompletionDate!! > LocalDate.of(2026, 6, 1))
    }

    @Test fun manualForecastCountsCurrentMonthWithoutDeposit() {
        val c = listOf(contribution(100, LocalDate.of(2026, 11, 3)))
        val f = SavingsForecast.calculate(goal(target = 300, contributions = c), today)
        // Offen 200, Rate 100: Dezember und Januar.
        assertEquals(LocalDate.of(2027, 1, 1), f.estimatedCompletionDate)
    }

    @Test fun manualForecastSkipsCurrentMonthAfterDeposit() {
        val c = listOf(contribution(100, LocalDate.of(2026, 11, 3)), contribution(100, LocalDate.of(2026, 12, 1)))
        val f = SavingsForecast.calculate(goal(target = 400, contributions = c), today)
        // Offen 200, Rate 100: der Dezember ist schon belegt, also Januar und Februar.
        assertEquals(LocalDate.of(2027, 2, 1), f.estimatedCompletionDate)
    }

    @Test fun manualOnTrackComparesMonthOnly() {
        val c = listOf(contribution(100, LocalDate.of(2026, 11, 3)))
        // Fertig im Januar 2027: ein Zieldatum mitten im Januar genügt.
        val f = SavingsForecast.calculate(goal(target = 300, targetDate = LocalDate.of(2027, 1, 15), contributions = c), today)
        assertEquals(true, f.isOnTrack)
    }

    @Test fun automaticForecastUsesInstallmentDates() {
        val g = goal(target = 1000, targetDate = LocalDate.of(2027, 10, 1), automatic = true, amount = 100)
        val f = SavingsForecast.calculate(g, today)
        // 10 Raten ab 1.1.2027: die letzte am 1.10.2027, der Tag zählt.
        assertEquals(LocalDate.of(2027, 10, 1), f.estimatedCompletionDate)
        assertEquals(true, f.isOnTrack)
        val tight = SavingsForecast.calculate(g.copy(targetDate = LocalDate.of(2027, 9, 30)), today)
        assertEquals(false, tight.isOnTrack)
    }

    @Test fun automaticForecastIgnoresBookedAndSkippedInstallments() {
        val g = goal(target = 1000, automatic = true, amount = 100)
        val booked = SavingsForecast.calculate(g, today, bookedOccurrences = setOf(LocalDate.of(2027, 1, 1)))
        assertEquals(LocalDate.of(2027, 11, 1), booked.estimatedCompletionDate)
        val skipped = SavingsForecast.calculate(g.copy(skipped = "2027-01-01,2027-02-01"), today)
        assertEquals(LocalDate.of(2027, 12, 1), skipped.estimatedCompletionDate)
    }

    @Test fun anExactMultipleOfTheRateIsNotRoundedUpAMonthLate() {
        // 100 € in 3 Monaten: Rate 33,333…; der Rest von 100 € dauert genau 3 Monate, nicht 4 (iOS rechnet über Double).
        assertEquals(3, SavingsForecast.monthsFor(BigDecimal(100), BigDecimal(100).divide(BigDecimal(3), java.math.MathContext.DECIMAL128)))
        assertEquals(4, SavingsForecast.monthsFor(BigDecimal(101), BigDecimal(100).divide(BigDecimal(3), java.math.MathContext.DECIMAL128)))
        val deposits = listOf(contribution(50, LocalDate.of(2026, 10, 5)), contribution(25, LocalDate.of(2026, 11, 5)), contribution(25, today))
        val f = SavingsForecast.calculate(goal(target = 200, contributions = deposits), today)
        assertTrue("Fertig spätestens im März 2027, war: ${f.estimatedCompletionDate}", f.estimatedCompletionDate!! <= LocalDate.of(2027, 3, 1))
    }

    /** In Berlin gebuchte Termine werden auch in New York nicht noch einmal eingeplant (#505). */
    @Test fun bookedDatesStayBookedInAnotherZone() {
        val berlin = ZoneId.of("Europe/Berlin")
        val newYork = ZoneId.of("America/New_York")
        val due = LocalDate.of(2026, 12, 1)
        val booked = Contribution("b", "h", "g", BigDecimal(100), due.atStartOfDay(berlin).toInstant(), "", true, due)
        val plan = goal(target = 300, contributions = listOf(booked), automatic = true, amount = 100)
        val f = SavingsForecast.calculate(plan, due, newYork)
        // Offen 200: Januar und Februar.
        assertEquals(LocalDate.of(2027, 2, 1), f.estimatedCompletionDate)
    }
}
