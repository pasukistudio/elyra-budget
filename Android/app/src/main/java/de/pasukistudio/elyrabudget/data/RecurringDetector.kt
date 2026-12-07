package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.math.MathContext
import java.time.Instant
import java.time.LocalDate
import java.time.temporal.ChronoUnit
import kotlin.math.abs

/** Ein Vorschlag für eine Ausgabe, die ungefähr monatlich wiederkehrt. */
data class RecurringCandidate(
    val title: String,
    val amount: BigDecimal,
    val lastDate: LocalDate,
    val lastBookedAt: Instant,
    val budgetId: String?,
    val householdId: String,
    val occurrences: Int,
)

/** Die Angaben für neue Fixkosten aus einem Vorschlag. */
data class FixedCostDraft(
    val title: String,
    val amount: BigDecimal,
    val frequency: Frequency,
    val schedule: Schedule,
    val anchor: LocalDate,
    val dayOfMonth: Int,
    val automatic: Boolean,
    val reminder: Boolean,
)

/** Erkennt wiederkehrende Ausgaben wie `RecurringTransactionDetector` in der iOS-App. */
object RecurringDetector {
    /**
     * @param existingFixedCosts Vorhandene Fixkosten; ihre Muster werden nicht erneut vorgeschlagen, auch
     * nach dem Umbenennen.
     */
    fun detect(transactions: List<Tx>, existingFixedCosts: List<FixedCost> = emptyList()): List<RecurringCandidate> {
        val known = existingFixedCosts.map { normalize(it.title) }.toSet()
        // Buchungen aus Fixkosten und Sparplänen sind schon wiederkehrend und kein Vorschlag.
        val candidates = transactions.filter {
            it.type == TransactionType.EXPENSE && it.fixedCostId == null && it.savingsGoalId == null &&
                normalize(it.title) !in known
        }
            .groupBy { normalize(it.title) }
            .values.mapNotNull { rows ->
                val sorted = rows.sortedBy { it.bookedAt }
                if (sorted.size < 2) return@mapNotNull null
                val gaps = sorted.zipWithNext { a, b -> (b.bookedAt.epochSecond - a.bookedAt.epochSecond) / 86_400.0 }
                if (gaps.none { it in 20.0..40.0 }) return@mapNotNull null
                val average = sorted.fold(BigDecimal.ZERO) { sum, t -> sum + t.amount.abs() }
                    .divide(BigDecimal(sorted.size), MathContext.DECIMAL64)
                if (!sorted.all { difference(it.amount.abs(), average) <= BigDecimal("0.1") }) return@mapNotNull null
                val latest = sorted.last()
                RecurringCandidate(
                    title = latest.title,
                    amount = average.setScale(2, java.math.RoundingMode.HALF_UP),
                    lastDate = latest.date,
                    lastBookedAt = latest.bookedAt,
                    budgetId = latest.budgetId,
                    householdId = latest.householdId,
                    occurrences = sorted.size,
                )
            }
            .sortedBy { it.title.lowercase() }

        // Fixkosten, deren Name zu keiner Buchung passt, wurden vielleicht umbenannt.
        val bookedTitles = transactions.map { normalize(it.title) }.toSet()
        val remaining = candidates.toMutableList()
        for (cost in existingFixedCosts.filter { normalize(it.title) !in bookedTitles }) {
            // Eine Fixkost steht nur für ein Muster.
            val index = remaining.indexOfFirst { covers(cost, it) }
            if (index >= 0) remaining.removeAt(index)
        }
        return remaining
    }

    /** Dieselbe monatliche Zahlung unter anderem Namen: Betrag, Budget und Bereich stimmen, die letzte Buchung liegt nah an einem Termin. */
    private fun covers(cost: FixedCost, candidate: RecurringCandidate): Boolean {
        if (cost.frequency != Frequency.MONTHLY || cost.amount.compareTo(candidate.amount) != 0 ||
            cost.budgetId != candidate.budgetId || cost.householdId != candidate.householdId
        ) return false
        // Die Nachbarmonate fangen eine Buchung um den Monatswechsel ab.
        return (-1L..1L).any { offset ->
            val due = Recurrence.scheduled(candidate.lastDate.plusMonths(offset), cost.schedule, cost.dayOfMonth)
            abs(ChronoUnit.DAYS.between(due, candidate.lastDate)) <= 3
        }
    }

    /**
     * Die Fixkosten zu einem Vorschlag: monatlich am selben Tag wie die letzte Buchung, Start im Folgemonat
     * (die letzte Buchung gibt es schon), manuell gebucht und mit Erinnerung. Fällt die letzte Buchung auf
     * den 31., bleibt der Tag 31 und kürzt sich je Monat auf dessen Länge.
     */
    fun makeFixedCost(candidate: RecurringCandidate): FixedCostDraft {
        val day = candidate.lastDate.dayOfMonth
        return FixedCostDraft(
            title = candidate.title.trim(),
            amount = candidate.amount,
            frequency = Frequency.MONTHLY,
            schedule = Schedule.FIXED_DAY,
            anchor = Recurrence.next(candidate.lastDate, Frequency.MONTHLY, Schedule.FIXED_DAY, day),
            dayOfMonth = day,
            automatic = false,
            reminder = true,
        )
    }

    private fun normalize(value: String) = value.trim().lowercase()

    private fun difference(value: BigDecimal, reference: BigDecimal): BigDecimal {
        if (reference.signum() <= 0) return BigDecimal.ONE
        return (value - reference).abs().divide(reference, MathContext.DECIMAL64)
    }
}
