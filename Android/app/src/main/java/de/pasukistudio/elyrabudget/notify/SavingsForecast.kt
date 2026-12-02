package de.pasukistudio.elyrabudget.notify

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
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

        fun calculate(goal: Goal, asOf: LocalDate, zone: ZoneId = ZoneId.systemDefault()): SavingsForecast {
            val saved = goal.saved(asOf)
            val rate = monthlyRate(goal, asOf, zone)
            val target = goal.targetAmount?.takeIf { it.signum() > 0 }
                ?: return SavingsForecast(rate, null, null, null, "Für dieses Sparziel ist kein Zielbetrag festgelegt.")
            val remaining = (target - saved).max(BigDecimal.ZERO)
            if (remaining.signum() == 0) {
                return SavingsForecast(rate, BigDecimal.ZERO, null, true, "Dieses Sparziel ist erreicht.")
            }

            val required = requiredMonthly(remaining, goal.targetDate, asOf)
            val completion = completionDate(remaining, rate, asOf)
            val onTrack: Boolean? = run {
                val targetDate = goal.targetDate ?: return@run null
                val done = completion ?: return@run null
                done <= targetDate
            }
            val explanation = when {
                rate == null -> "Noch nicht genug Einzahlungen für eine verlässliche Prognose."
                goal.targetDate != null && goal.targetDate < asOf -> "Das Zieldatum ist bereits überschritten."
                onTrack == false -> "Der aktuelle Sparbetrag reicht voraussichtlich nicht bis zum Zieldatum."
                else -> null
            }
            return SavingsForecast(rate, required, completion, onTrack, explanation)
        }

        private fun BigDecimal.over(divisor: Int): BigDecimal = divide(BigDecimal(divisor), scale, RoundingMode.HALF_UP)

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

        private fun completionDate(remaining: BigDecimal, rate: BigDecimal?, asOf: LocalDate): LocalDate? {
            if (rate == null || rate.signum() <= 0) return null
            val months = maxOf(remaining.divide(rate, 0, RoundingMode.CEILING).toInt(), 1)
            return asOf.withDayOfMonth(1).plusMonths(months.toLong())
        }
    }
}
