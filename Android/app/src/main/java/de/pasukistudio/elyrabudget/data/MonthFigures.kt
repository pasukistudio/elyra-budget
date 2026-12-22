package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.math.BigDecimal
import java.time.YearMonth
import java.time.ZoneId

/** Wie stark eine Buchung dieses Budget belastet; Fixkosten zählen nur, wo das Budget sie anrechnet. */
fun Budget?.impact(t: Tx): BigDecimal =
    if (this != null && !includesFixedCosts && t.fixedCostId != null) BigDecimal.ZERO else t.impact

/** Zustand des Monatsbudgets in der Übersicht, wie `MonthlyBudgetStatus` in iOS. */
enum class MonthlyBudgetStatus {
    NO_LIMIT, GREEN, ORANGE, WARNING, EXHAUSTED, EXCEEDED;

    companion object {
        /** Schwellen werden abgesichert: nie negativ, Orange nie unter Grün. */
        fun resolve(used: BigDecimal, limit: BigDecimal, greenThreshold: Double, orangeThreshold: Double): MonthlyBudgetStatus {
            if (limit.signum() <= 0) return NO_LIMIT
            val green = maxOf(greenThreshold, 0.0)
            val orange = maxOf(orangeThreshold, green)
            val compared = used.compareTo(limit)
            if (compared > 0) return EXCEEDED
            if (compared == 0) return EXHAUSTED
            val ratio = used.toDouble() / limit.toDouble()
            return when {
                ratio < green -> GREEN
                ratio < orange -> ORANGE
                else -> WARNING
            }
        }
    }
}

/** Ein Budget im Monat in Zahlen, die aufgehen, wie `BudgetMonthFigures` in iOS. */
data class BudgetMonthFigures(val countedExpenses: BigDecimal, val refunds: BigDecimal, val notCounted: BigDecimal) {
    val occupied: BigDecimal get() = countedExpenses - refunds

    companion object {
        fun of(budget: Budget?, transactions: List<Tx>): BudgetMonthFigures {
            var counted = BigDecimal.ZERO
            var all = BigDecimal.ZERO
            var refunds = BigDecimal.ZERO
            for (t in transactions) when (t.type) {
                TransactionType.EXPENSE -> { counted += budget.impact(t); all += t.amount.abs() }
                TransactionType.REFUND -> refunds += t.amount.abs()
                TransactionType.INCOME -> Unit
            }
            return BudgetMonthFigures(counted, refunds, all - counted)
        }
    }
}

data class AnalyticsCategory(val budgetId: String?, val name: String, val amount: BigDecimal, val colorHex: String? = null, val iconName: String? = null)

/** Ausgaben und Einnahmen eines Monats für die Reihe der Statistik, wie `AnalyticsMonth` in iOS. */
data class AnalyticsMonth(val month: YearMonth, val spent: BigDecimal, val income: BigDecimal) {
    companion object {
        /** Ob das kleine Diagramm der Ausgaben etwas zu zeichnen hat. */
        fun hasSpending(months: List<AnalyticsMonth>): Boolean = months.any { it.spent.signum() > 0 }

        /** Die Monate bis [endingAt], älteste zuerst, gezählt wie [AnalyticsSummary]. [transactions] sind die des gewählten Bereichs. */
        fun history(
            snapshot: Snapshot, transactions: List<Tx>, endingAt: YearMonth, count: Int = 4, zone: ZoneId = ZoneId.systemDefault(),
        ): List<AnalyticsMonth> {
            val months = (count - 1 downTo 0).map { endingAt.minusMonths(it.toLong()) }
            val byMonth = transactions.groupBy { YearMonth.from(it.bookedAt.atZone(zone)) }
            return months.map { month ->
                val summary = AnalyticsSummary.of(snapshot, byMonth[month].orEmpty())
                AnalyticsMonth(month, summary.spent, summary.income)
            }
        }
    }
}

/** Die Zahlen der Statistik, gerechnet wie in der Übersicht, wie `AnalyticsSummary` in iOS. */
data class AnalyticsSummary(val spent: BigDecimal, val income: BigDecimal, val refunds: BigDecimal, val categories: List<AnalyticsCategory>) {
    /** Einnahmen minus Ausgaben („Übrig geblieben“). */
    val leftOver: BigDecimal get() = income - spent

    companion object {
        fun of(snapshot: Snapshot, transactions: List<Tx>): AnalyticsSummary {
            val spent = transactions.fold(BigDecimal.ZERO) { sum, t -> sum + snapshot.impact(t) }
            val income = transactions.filter { it.type == TransactionType.INCOME }.fold(BigDecimal.ZERO) { sum, t -> sum + t.amount.abs() }
            val refunds = transactions.filter { it.type == TransactionType.REFUND }.fold(BigDecimal.ZERO) { sum, t -> sum + t.amount.abs() }
            val used = transactions.mapNotNull { snapshot.budget(it.budgetId) }.distinctBy { it.id }
            val names = used.map { it.name }
            val categories = transactions.groupBy { snapshot.budget(it.budgetId)?.id }.mapNotNull { (id, rows) ->
                val amount = rows.fold(BigDecimal.ZERO) { sum, t -> sum + snapshot.impact(t) }
                if (amount.signum() <= 0) return@mapNotNull null
                val budget = used.firstOrNull { it.id == id } ?: return@mapNotNull AnalyticsCategory(null, Texts.s(R.string.data_no_budget), amount)
                // Gleichnamige Budgets bleiben getrennt; sie können in verschiedenen Bereichen liegen.
                val area = snapshot.household(budget.householdId)?.name
                val name = if (names.count { it == budget.name } > 1 && area != null) "${budget.name} ($area)" else budget.name
                AnalyticsCategory(id, name, amount, budget.colorHex, budget.iconName)
            }.sortedByDescending { it.amount }
            return AnalyticsSummary(spent, income, refunds, categories)
        }
    }
}
