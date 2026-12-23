package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.math.RoundingMode
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId

/**
 * Der Monat Tag für Tag, wie `DayBudget` in iOS; dieselben Fälle prüft `shared-tests/daily-budget.json`.
 *
 * - Reserviert sind die Fixkosten des Monats (gebuchte, im laufenden und in späteren Monaten auch offene) und
 *   gebuchtes automatisches Sparen. Es zählt nur, was ein Budget belastet: nicht, was ein Sparziel deckt, und nichts
 *   bei Budgets, die Fixkosten nicht anrechnen.
 * - Das Tagesbudget ist der Rest des Limits, verteilt auf die Tage des Monats, nie unter null.
 * - Ein Tag misst sich an allem anderen, was an ihm gebucht ist; Rückerstattungen mindern ihn.
 */
class DayBudget private constructor(
    val month: YearMonth,
    val limit: BigDecimal,
    val bookedFixed: BigDecimal,
    /** Fixkosten des Monats, die noch zu buchen sind. */
    val openFixed: BigDecimal,
    /** Gebuchtes automatisches Sparen. */
    val savings: BigDecimal,
    private val days: Map<Int, Day>,
) {
    data class Day(
        /** Alles, was das Budget an diesem Tag belastet. */
        val spent: BigDecimal = BigDecimal.ZERO,
        /** Ohne Fixkosten und automatisches Sparen. */
        val variable: BigDecimal = BigDecimal.ZERO,
        val fixed: BigDecimal = BigDecimal.ZERO,
        val saving: BigDecimal = BigDecimal.ZERO,
        val income: BigDecimal = BigDecimal.ZERO,
        val bookingCount: Int = 0,
    )

    val dayCount: Int get() = month.lengthOfMonth()
    val fixed: BigDecimal get() = bookedFixed + openFixed
    val reserved: BigDecimal get() = fixed + savings
    val variable: BigDecimal get() = days.values.fold(BigDecimal.ZERO) { sum, d -> sum + d.variable }

    /** Was [perRemainingDay] auf die Tage verteilt, die noch kommen. */
    val freeForRemainingDays: BigDecimal get() = limit - reserved - variable

    /** Das Tagesbudget. */
    val allowance: BigDecimal get() = perDay(limit - reserved, dayCount, limit)

    /** Der Tag dieses Monats mit der Nummer; leer ohne Buchungen. */
    fun day(number: Int): Day = days[number] ?: Day()

    /** Die Zahlen eines Datums; leer in einem anderen Monat. */
    fun day(date: LocalDate): Day = if (YearMonth.from(date) == month) day(date.dayOfMonth) else Day()

    /** Was für jeden Resttag bleibt, heute eingeschlossen; null außerhalb des laufenden Monats und ohne Limit. */
    fun perRemainingDay(today: LocalDate = LocalDate.now()): BigDecimal? {
        if (limit.signum() <= 0 || YearMonth.from(today) != month) return null
        return perDay(freeForRemainingDays, dayCount - today.dayOfMonth + 1, limit)
    }

    /** Was der Ring eines Tages zeigt: der Anteil am Tagesbudget oder, weit darüber, der Betrag darüber. */
    data class Ring(val share: Double, val amountOver: BigDecimal?) {
        companion object {
            fun of(variable: BigDecimal, allowance: BigDecimal): Ring = when {
                allowance.signum() > 0 -> Ring(
                    (variable.toDouble() / allowance.toDouble()).coerceAtLeast(0.0),
                    if (variable > allowance * BigDecimal(2)) variable - allowance else null,
                )
                variable.signum() > 0 -> Ring(1.0, variable - allowance)
                else -> Ring(0.0, null)
            }
        }
    }

    companion object {
        /** Die Zahlen des Monats für die Bereiche [households]; [limit] ist deren Monatsbudget zusammen. */
        fun of(
            snapshot: Snapshot, households: Set<String>, month: YearMonth, limit: BigDecimal,
            today: LocalDate = LocalDate.now(), zone: ZoneId = ZoneId.systemDefault(),
        ): DayBudget {
            val days = mutableMapOf<Int, Day>()
            for (t in snapshot.transactions) {
                val date = t.date(zone)
                if (t.householdId !in households || YearMonth.from(date) != month) continue
                val impact = snapshot.impact(t)
                val old = days[date.dayOfMonth] ?: Day()
                val base = old.copy(
                    spent = old.spent + impact,
                    income = if (t.type == TransactionType.INCOME) old.income + t.amount.abs() else old.income,
                    bookingCount = old.bookingCount + 1,
                )
                days[date.dayOfMonth] = when {
                    t.fixedCostId != null -> base.copy(fixed = old.fixed + impact)
                    // Vom Sparplan gebucht; eine Einzahlung von Hand ist Tagesgeld.
                    t.savingsGoalId != null && t.savingsGoalOccurrence != null -> base.copy(saving = old.saving + impact)
                    else -> base.copy(variable = old.variable + impact)
                }
            }
            return DayBudget(
                month, limit,
                bookedFixed = days.values.fold(BigDecimal.ZERO) { sum, d -> sum + d.fixed },
                // Vergangene Monate zählen nur Gebuchtes.
                openFixed = if (month < YearMonth.from(today)) BigDecimal.ZERO else openFixedCosts(snapshot, households, month, zone),
                savings = days.values.fold(BigDecimal.ZERO) { sum, d -> sum + d.saving },
                days = days,
            )
        }

        /** Die noch nicht gebuchten Fixkosten des Monats, ohne das, was ein Sparziel decken wird. */
        private fun openFixedCosts(snapshot: Snapshot, households: Set<String>, month: YearMonth, zone: ZoneId): BigDecimal {
            var total = BigDecimal.ZERO
            for (cost in snapshot.fixedCosts) {
                // Auf ein beendetes Budget wird ohne Budget gebucht, dort zählt der Betrag voll.
                val budget = snapshot.budget(cost.budgetId)?.takeIf { !it.isArchived }
                if (cost.householdId !in households || budget?.includesFixedCosts == false) continue
                val booked = snapshot.transactions.filter { it.fixedCostId.equals(cost.id, ignoreCase = true) }
                    .mapNotNull { it.fixedCostOccurrence }.toSet()
                val goal = snapshot.goals.firstOrNull { !it.isArchived && !it.isReserve && it.fixedCostId == cost.id }
                var used = BigDecimal.ZERO
                for (payment in cost.plannedPayments(month.atEndOfMonth(), snapshot.transactions, month.atDay(1))) {
                    if (payment.date in booked) continue
                    val saved = (goal?.coverable(payment.date, zone) ?: BigDecimal.ZERO) - used
                    val covered = saved.max(BigDecimal.ZERO).min(payment.amount)
                    used += covered
                    total += payment.amount - covered
                }
            }
            return total
        }

        /** [amount] auf [days] verteilt, auf Cent abgerundet, nie unter null. */
        fun perDay(amount: BigDecimal, days: Int, limit: BigDecimal): BigDecimal =
            if (limit.signum() <= 0 || amount.signum() <= 0 || days <= 0) BigDecimal.ZERO
            else amount.divide(BigDecimal(days), 2, RoundingMode.DOWN)

        /** Wie ein Tag zum Tagesbudget steht, mit den Schwellen des Bereichs. */
        fun status(
            variable: BigDecimal, allowance: BigDecimal, limit: BigDecimal, greenPercent: Int, orangePercent: Int,
        ): MonthlyBudgetStatus = when {
            limit.signum() <= 0 -> MonthlyBudgetStatus.NO_LIMIT
            // Die Fixkosten füllen den ganzen Monat: Jede Ausgabe ist zu viel.
            allowance.signum() <= 0 -> if (variable.signum() > 0) MonthlyBudgetStatus.EXCEEDED else MonthlyBudgetStatus.GREEN
            else -> MonthlyBudgetStatus.resolve(variable, allowance, greenPercent / 100.0, orangePercent / 100.0)
        }

        /** Der Tag einer neuen Buchung beim Blick auf [month]: heute, sonst der letzte eines vergangenen oder der erste eines kommenden Monats. */
        fun bookingDate(month: YearMonth, today: LocalDate = LocalDate.now()): LocalDate = when {
            YearMonth.from(today) == month -> today
            YearMonth.from(today) < month -> month.atDay(1)
            else -> month.atEndOfMonth()
        }
    }
}
