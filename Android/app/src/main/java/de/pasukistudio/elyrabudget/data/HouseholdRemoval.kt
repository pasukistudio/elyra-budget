package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
/** Was zu einem Bereich auf dem Gerät gehört. */
data class AreaContents(val transactions: Int, val budgets: Int, val fixedCosts: Int, val goals: Int) {
    val summary: String get() = listOf(
        Texts.n(R.plurals.data_area_transactions, transactions),
        Texts.n(R.plurals.data_area_budgets, budgets),
        Texts.n(R.plurals.data_area_fixed_costs, fixedCosts),
        Texts.n(R.plurals.data_area_goals, goals),
    ).joinToString(", ")
}

fun Repository.contentsOf(household: String): AreaContents = AreaContents(
    transactions = store.all(Table.TRANSACTIONS, household).size,
    budgets = store.all(Table.BUDGETS, household).size,
    fixedCosts = store.all(Table.FIXED_COSTS, household).size + store.all(Table.INSTALLMENT_PLANS, household).size,
    goals = store.all(Table.SAVINGS_GOALS, household).size,
)

/**
 * Nimmt einen Bereich samt allen Zeilen vom Gerät, nur lokal; im Konto ändert sich nichts.
 * Der Abgleichstand des Bereichs muss der Aufrufer gleichzeitig vergessen, sonst gälte das
 * Entfernen beim nächsten Abgleich als Löschen auf dem Server. Gibt die Pfade der Belege
 * zurück, damit der Aufrufer die Dateien entfernt.
 */
fun Repository.removeHousehold(household: String): List<String> = store.transaction {
    val receiptPaths = store.all(Table.TRANSACTIONS, household).mapNotNull { it.str(ReceiptColumn) }
    // Kinder vor Eltern.
    for (table in Table.entries.reversed()) {
        if (table == Table.HOUSEHOLDS) continue
        for (row in store.all(table, household)) store.delete(table, row.id())
    }
    store.delete(Table.HOUSEHOLDS, household)
    receiptPaths
}

private const val ReceiptColumn = "receipt_path"

/** „Persönlich“ bleibt für immer; nur ein überzähliger zweiter darf weg. */
fun isPermanentArea(area: Household, all: List<Household>): Boolean =
    area.isPersonal(all) && Household.personalAreas(all).none { it.id != area.id && !it.isArchived }
