package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.RowStore
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import kotlinx.serialization.json.JsonPrimitive

/**
 * Erster Kontakt eines noch keinem Konto zugeordneten Geräts: Hat das Konto schon
 * einen Bereich „Persönlich“ und das Gerät auch einen (mit anderer Id), würde der
 * Abgleich beide behalten. Dann zieht der Inhalt des lokalen Bereichs in den des
 * Kontos um, der Bereich bekommt dessen Kennung. Es geht nichts verloren.
 *
 * Das passiert nicht, wenn es nicht eindeutig ist: mehrere „Persönlich“ im Konto,
 * mehrere lokal, oder ein Beleg, dessen Datei hier fehlt (der Pfad nennt den Bereich,
 * die Datei zieht also mit um). Dann bleibt alles wie es ist und die Nutzerin kann
 * die Bereiche selbst ordnen. Die Monatsbudgets bekommen ihre feste ID im neuen Bereich.
 *
 * Gibt zurück, ob umgezogen wurde.
 */
suspend fun mergeLocalPersonalIntoAccount(repo: Repository, backend: SyncBackend, files: AccountTakeover.ReceiptWriter? = null): Boolean =
    mergeLocalPersonalIntoAccount(repo.store, backend, files) != null

/**
 * Wie oben. [among] sind die Bereiche, in denen gesucht wird: alle des Kontos, oder nach einem Import die vom Gerät
 * genommenen. Gibt die übernommene ID zurück.
 */
internal suspend fun mergeLocalPersonalIntoAccount(store: RowStore, backend: SyncBackend, files: ReceiptFiles?, among: List<String>? = null): String? {
    val allLocal = store.all(Table.HOUSEHOLDS).map(Household::of)
    val local = Household.personalAreas(allLocal).filter { !it.isArchived }
    if (local.size != 1) return null
    val mine = local.single()

    // Nur ein Bereich, in dem niemand sonst ist, kann der eigene sein: Ein geteilter Bereich namens „Personal“ gehört seinem Besitzer.
    val shared = backend.sharedHouseholds()
    val remote = (among ?: backend.householdIds()).filter { it != mine.id && it !in shared }.mapNotNull { id ->
        backend.rows(Table.HOUSEHOLDS, id, 0, backend.sequence(id))
            .lastOrNull { it.id() == id && it.str("deleted_at") == null }
    }.filter { Household.of(it).let { area -> area.hasPersonalName && !area.isArchived } }
    if (remote.size != 1 || backend.householdIds().contains(mine.id)) return null
    val theirs = remote.single()
    val target = theirs.id()
    // Das hiesige hat nur die Währung seiner Region, nie für das Konto gewählt: Stehen dort schon Beträge, gilt
    // die des Kontos (#544). Ein leerer Bereich nimmt die des Geräts, wie ein neuer.
    val currency = theirs.str("currency")?.takeIf { it in Currencies.known && holdsAmounts(backend, target, theirs) }

    // Der Pfad eines Belegs nennt den Bereich: Die Datei zieht unter dem neuen Pfad mit um.
    val receiptMoves = mutableMapOf<String, Pair<String, ByteArray>>()
    for (row in store.all(Table.TRANSACTIONS, mine.id)) {
        val path = row.str("receipt_path") ?: continue
        val data = files?.read(path) ?: return null
        receiptMoves[row.id()] = ReceiptPath.make(target, row.id(), ReceiptPath.filename(path) ?: "beleg.jpg") to data
    }
    for ((_, move) in receiptMoves) files?.write(move.first, move.second)

    store.transaction {
        for (table in Table.entries) {
            if (table == Table.HOUSEHOLDS) continue
            for (row in store.all(table, mine.id)) {
                var moved = row + ("household_id" to JsonPrimitive(target))
                if (table == Table.TRANSACTIONS) receiptMoves[row.id()]?.let { moved = moved + ("receipt_path" to F.s(it.first)) }
                if (table == Table.ALLOCATIONS) {
                    // Die ID des Monatsbudgets hängt vom Bereich ab (wie auf iOS).
                    val month = F.date(row.str("month"))
                    if (month != null) {
                        store.delete(table, row.id())
                        store.put(table, moved + ("id" to F.s(DeterministicId.allocation(target, month))))
                        continue
                    }
                }
                store.put(table, moved)
            }
        }
        // Der Bereich bleibt unter der Kennung des Kontos hier, auch wenn der Abgleich gleich scheitert;
        // beim ersten Holen gewinnt die Zeile des Servers.
        store.get(Table.HOUSEHOLDS, mine.id)?.let {
            val taken = if (currency == null) it else it + ("currency" to F.s(currency))
            store.put(Table.HOUSEHOLDS, taken + ("id" to F.s(target)))
        }
        store.delete(Table.HOUSEHOLDS, mine.id)
    }
    return target
}

/** Ob im Bereich des Kontos schon ein Betrag eingetragen wurde. */
private suspend fun holdsAmounts(backend: SyncBackend, area: String, household: Row): Boolean {
    if ((household.dec("standard_monthly_budget")?.signum() ?: 0) != 0) return true
    val upTo = backend.sequence(area)
    return listOf(Table.ALLOCATIONS, Table.TRANSACTIONS, Table.BUDGETS, Table.FIXED_COSTS, Table.SAVINGS_GOALS, Table.INSTALLMENT_PLANS).any { table ->
        val live = backend.rows(table, area, 0, upTo).filter { it.str("deleted_at") == null }
        // Ein Budget ohne Limit trägt keinen Betrag.
        // Ein Monatsbudget eines einzelnen Monats zählt nur mit Betrag.
        when (table) {
            Table.BUDGETS -> live.any { (it.dec("spending_limit")?.signum() ?: 0) != 0 }
            Table.ALLOCATIONS -> live.any { (it.dec("amount")?.signum() ?: 0) != 0 }
            else -> live.isNotEmpty()
        }
    }
}
