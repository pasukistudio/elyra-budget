package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.time.YearMonth

/** Was das Blatt „Monatsbudget“ an einem Bereich ändert, wie `MonthlyBudgetChange` in iOS. */
data class MonthlyBudgetChange(
    /** Das Budget für jeden Monat ohne eigenen Wert; 0 heißt kein Limit, null lässt, was der Bereich jetzt hat. */
    val standard: BigDecimal? = null,
    /** Der Wert des Monats; null folgt dem Standard. */
    val monthValue: BigDecimal? = null,
    /** Lässt den Wert des Monats, wie er ist, was auch immer [monthValue] sagt. */
    val keepsMonthValue: Boolean = false,
)

/**
 * Die zwei Beträge des Blatts, wie sie in den Feldern stehen; leer ist null. Einmal beim Öffnen mit [of] bilden
 * und mit `copy` ändern.
 */
data class MonthlyBudgetDraft(
    val standard: BigDecimal?,
    val monthValue: BigDecimal?,
    private val openedStandard: BigDecimal? = standard,
    private val openedMonthValue: BigDecimal? = monthValue,
) {
    /**
     * Was niemand angefasst hat, bleibt: Ein Monatswert gleich dem Standard ist bewusst gesetzt, und ein
     * inzwischen anderswo geänderter Standard wird nicht zurückgeschrieben.
     */
    val change: MonthlyBudgetChange
        get() = MonthlyBudgetChange(
            standard = if (same(standard, openedStandard)) null else (standard ?: BigDecimal.ZERO).max(BigDecimal.ZERO),
            monthValue = monthValue,
            keepsMonthValue = same(monthValue, openedMonthValue),
        )

    val isChanged: Boolean get() = change.standard != null || !change.keepsMonthValue

    private fun same(a: BigDecimal?, b: BigDecimal?) = if (a == null || b == null) a == b else a.compareTo(b) == 0

    companion object {
        fun of(snapshot: Snapshot, household: Household, month: YearMonth) = MonthlyBudgetDraft(
            standard = household.standardMonthlyBudget.takeIf { it.signum() > 0 },
            monthValue = snapshot.allocations[household.id to month],
        )
    }
}
