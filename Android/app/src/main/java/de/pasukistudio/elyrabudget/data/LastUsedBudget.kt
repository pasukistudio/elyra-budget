package de.pasukistudio.elyrabudget.data

/** Das Budget der letzten neuen Buchung eines Bereichs, um es wieder vorzuschlagen, wie in iOS. Gespeichert in `AppSettings`. */
object LastUsedBudget {
    fun key(household: String) = "last_budget.${household.lowercase()}"

    fun proposal(stored: String?, household: String, budgets: List<Budget>): Budget? =
        stored?.let { id -> budgets.firstOrNull { it.id == id && it.householdId == household && !it.isArchived } }
}
