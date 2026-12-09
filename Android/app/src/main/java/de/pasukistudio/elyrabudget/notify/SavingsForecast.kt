package de.pasukistudio.elyrabudget.notify

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.Recurrence
import de.pasukistudio.elyrabudget.data.Skipped
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.localDate
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId

/**
 * Prognose für ein Sparziel, wie `SavingsGoalForecast` in der iOS-App.
 * Rein rechnend, ohne Android-Klassen.
 */
data class SavingsForecast(
    val monthlyRate: BigDecimal?,
    val requiredMonthlyAmount: BigDecimal?,
    val estimatedCompletionDate: LocalDate?,
    val isOnTrack: Boolean?,
    val explanation: String?,
) {
    companion object {
        private val scale = 10

        /** Termine eines Sparplans, die schon gebucht wurden (aus den Buchungen des Ziels). */
        fun bookedOccurrences(goalId: String, transactions: List<Tx>): Set<LocalDate> =
            transactions.mapNotNull { if (it.savingsGoalId == goalId) it.savingsGoalOccurrence else null }.toSet()

        fun calculate(
            goal: Goal,
            asOf: LocalDate,
            zone: ZoneId = ZoneId.systemDefault(),
            bookedOccurrences: Set<LocalDate> = emptySet(),
        ): SavingsForecast {
            val saved = goal.saved(asOf)
            val rate = monthlyRate(goal, asOf, zone)
            val target = goal.targetAmount?.takeIf { it.signum() > 0 }
                ?: return SavingsForecast(rate, null, null, null, Texts.s(R.string.system_forecast_no_target))
            val remaining = (target - saved).max(BigDecimal.ZERO)
            if (remaining.signum() == 0) {
                return SavingsForecast(rate, BigDecimal.ZERO, null, true, Texts.s(R.string.system_forecast_reached))
            }

            val required = requiredMonthly(remaining, goal.targetDate, asOf)
            val automaticCompletion = automaticCompletionDate(goal, remaining, asOf, bookedOccurrences)
            val completion = automaticCompletion ?: completionDate(
                remaining, rate, countsCurrentMonth = !hasDeposit(goal, asOf, zone), asOf,
            )
            val onTrack: Boolean? = run {
                val targetDate = goal.targetDate ?: return@run null
                val done = completion ?: return@run null
                // Planrate: genauer Termin. Durchschnitt: nur der Monat ist bekannt.
                if (automaticCompletion != null) done <= targetDate else done <= targetDate.withDayOfMonth(1)
            }
            val explanation = when {
                rate == null -> Texts.s(R.string.system_forecast_not_enough)
                goal.targetDate != null && goal.targetDate < asOf -> Texts.s(R.string.system_forecast_date_passed)
                onTrack == false -> Texts.s(R.string.system_forecast_not_on_track)
                else -> null
            }
            return SavingsForecast(rate, required, completion, onTrack, explanation)
        }

        /** Volle Genauigkeit wie `Decimal` in iOS; gerundet wird erst bei der Anzeige. */
        private fun BigDecimal.over(divisor: Int): BigDecimal = divide(BigDecimal(divisor), java.math.MathContext.DECIMAL128)

        /** Monate bis zum Rest, wie iOS über `Double` aufgerundet: 100 / 33,333… ist genau 3, nicht 4. */
        internal fun monthsFor(remaining: BigDecimal, rate: BigDecimal): Int =
            kotlin.math.ceil(remaining.divide(rate, java.math.MathContext.DECIMAL128).toDouble()).toInt()

        private fun monthlyRate(goal: Goal, asOf: LocalDate, zone: ZoneId): BigDecimal? {
            if (goal.automatic && goal.contributionAmount.signum() > 0) {
                val amount = goal.contributionAmount
                return when (goal.frequency) {
                    Frequency.DAILY -> (amount * BigDecimal(365)).over(12)
                    Frequency.WEEKLY -> (amount * BigDecimal(52)).over(12)
                    Frequency.MONTHLY -> amount
                    Frequency.QUARTERLY -> amount.over(3)
                    Frequency.HALF_YEARLY -> amount.over(6)
                    Frequency.YEARLY -> amount.over(12)
                }
            }
            val contributions = goal.contributions.filter { it.bookedAt.localDate(zone) <= asOf }
            if (contributions.isEmpty()) return null
            val total = contributions.fold(BigDecimal.ZERO) { sum, c -> sum + c.amount }
            if (total.signum() <= 0) return null
            val months = contributions.map { YearMonth.from(it.bookedAt.localDate(zone)) }.toSet()
            return total.over(months.size)
        }

        private fun requiredMonthly(remaining: BigDecimal, targetDate: LocalDate?, asOf: LocalDate): BigDecimal? {
            targetDate ?: return null
            val months = maxOf(
                java.time.temporal.ChronoUnit.MONTHS.between(YearMonth.from(asOf), YearMonth.from(targetDate)).toInt(), 1,
            )
            return remaining.over(months).setScale(2, RoundingMode.HALF_UP)
        }

        /** Monatsanfang, in dem der Rest erreicht wird. Der laufende Monat zählt, solange noch nichts eingezahlt wurde. */
        private fun completionDate(
            remaining: BigDecimal, rate: BigDecimal?, countsCurrentMonth: Boolean, asOf: LocalDate,
        ): LocalDate? {
            if (rate == null || rate.signum() <= 0) return null
            val months = maxOf(monthsFor(remaining, rate), 1)
            return asOf.withDayOfMonth(1).plusMonths((if (countsCurrentMonth) months - 1 else months).toLong())
        }

        /** Bei automatischem Plan: Termin der Rate, die das Ziel deckt (ab heute, ohne gebuchte und übersprungene). */
        private fun automaticCompletionDate(
            goal: Goal, remaining: BigDecimal, asOf: LocalDate, booked: Set<LocalDate>,
        ): LocalDate? {
            if (!goal.automatic || goal.contributionAmount.signum() <= 0) return null
            val needed = monthsFor(remaining, goal.contributionAmount)
            if (needed <= 0 || needed >= 5000) return null
            // Wie iOS: jede Einzahlung mit Termin deckt ihn, und vor dem Startdatum gibt es keine Termine.
            val covered = booked + goal.contributions.mapNotNull { it.occurrenceDate }
            val dates = Recurrence.dates(
                goal.anchorDate, goal.frequency, goal.schedule, goal.dayOfMonth, maxOf(goal.anchorDate, asOf), asOf.plusYears(30),
            ) { it !in covered && !Skipped.contains(goal.skipped, it) }
            return dates.getOrNull(needed - 1)
        }

        private fun hasDeposit(goal: Goal, asOf: LocalDate, zone: ZoneId): Boolean {
            val month = YearMonth.from(asOf)
            return goal.contributions.any {
                val day = it.bookedAt.localDate(zone)
                it.amount.signum() > 0 && YearMonth.from(day) == month && day <= asOf
            }
        }
    }
}
