package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.math.MathContext
import java.time.YearMonth
import java.time.ZoneId

/** Die Zahlen der Seite „Sparen“, wie `SavingsFigures` in iOS. */
object SavingsFigures {
    fun saved(goals: List<Goal>): BigDecimal = goals.fold(BigDecimal.ZERO) { sum, goal -> sum + goal.saved }

    /** Was die automatischen Pläne in einem durchschnittlichen Monat zurücklegen. */
    fun monthlyRate(goals: List<Goal>): BigDecimal = goals.fold(BigDecimal.ZERO) { sum, goal -> sum + monthlyRate(goal) }

    /** Ein erreichtes Ziel bekommt keine weiteren Buchungen und zählt nicht. */
    fun monthlyRate(goal: Goal): BigDecimal {
        val amount = goal.contributionAmount
        val completed = goal.targetAmount?.let { it.signum() > 0 && goal.saved >= it } == true
        if (!goal.automatic || amount.signum() <= 0 || completed) return BigDecimal.ZERO
        fun over(value: BigDecimal, divisor: Int) = value.divide(BigDecimal(divisor), MathContext.DECIMAL128)
        return when (goal.frequency) {
            Frequency.DAILY -> over(amount * BigDecimal(365), 12)
            Frequency.WEEKLY -> over(amount * BigDecimal(52), 12)
            Frequency.MONTHLY -> amount
            Frequency.QUARTERLY -> over(amount, 3)
            Frequency.HALF_YEARLY -> over(amount, 6)
            Frequency.YEARLY -> over(amount, 12)
        }
    }

    /** Der Sparstand am Ende eines Monats. */
    data class Point(val month: YearMonth, val total: BigDecimal)

    /**
     * Der Sparstand am Ende jedes der letzten `months` Monate. Beginnt einen Monat vor der ersten Einzahlung, damit es
     * eine Linie gibt. Der laufende Monat zählt wie der Sparstand selbst jede Einzahlung.
     */
    fun history(goal: Goal, now: YearMonth, months: Int = 6, zone: ZoneId = ZoneId.systemDefault()): List<Point> {
        val entries = goal.contributions.map { YearMonth.from(it.bookedAt.localDate(zone)) to it.amount }
        val first = entries.minOfOrNull { it.first } ?: return emptyList()
        val start = maxOf(minOf(first, now).minusMonths(1), now.minusMonths(months - 1L))
        return generateSequence(start) { it.plusMonths(1) }.takeWhile { it <= now }.map { month ->
            Point(month, entries.filter { month == now || it.first <= month }.fold(BigDecimal.ZERO) { sum, entry -> sum + entry.second })
        }.toList()
    }
}
