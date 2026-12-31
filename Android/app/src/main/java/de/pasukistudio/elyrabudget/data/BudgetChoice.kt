package de.pasukistudio.elyrabudget.data

/**
 * Das Budget im Buchungs-Editor und der Vorschlag dafür (das zuletzt benutzte), wie `TransactionEditorView` in iOS:
 * Eine Einnahme nimmt den Vorschlag zurück, zurück zur Ausgabe steht er wieder da.
 */
data class BudgetChoice(
    val area: String,
    val budgetId: String? = null,
    private val proposed: String? = null,
    private val proposedArea: String? = null,
    private val withdrawn: Boolean = false,
) {
    /** Was als Änderung zählt: Der Vorschlag ist keine Wahl der Person. */
    val chosen: String? get() = if (budgetId == proposed) null else budgetId ?: "-"

    fun pick(id: String?) = copy(budgetId = id)

    /** Budgets gehören zu einem Bereich; das gleichnamige im neuen Bereich geht mit. */
    fun moved(to: String, budgets: List<Budget>): BudgetChoice {
        val name = budgets.firstOrNull { it.id == budgetId }?.name
        val same = budgets.firstOrNull { it.householdId == to && !it.isArchived && name != null && it.name.equals(name, ignoreCase = true) }
        return copy(area = to, budgetId = same?.id)
    }

    fun typed(type: TransactionType): BudgetChoice = when {
        type == TransactionType.INCOME -> if (proposed != null && budgetId == proposed) copy(budgetId = null, withdrawn = true) else this
        !withdrawn -> this
        budgetId == null && proposedArea == area -> copy(budgetId = proposed, withdrawn = false)
        else -> copy(withdrawn = false)
    }

    companion object {
        fun proposing(area: String, budget: Budget?) =
            BudgetChoice(area, budget?.id, budget?.id, budget?.householdId)
    }
}
