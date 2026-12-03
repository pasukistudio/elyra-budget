package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import kotlinx.serialization.json.JsonPrimitive

/**
 * Erster Kontakt eines noch keinem Konto zugeordneten Geräts: Hat das Konto schon
 * einen Bereich „Persönlich“ und das Gerät auch einen (mit anderer Id), würde der
 * Abgleich beide behalten. Dann zieht der Inhalt des lokalen Bereichs in den des
 * Kontos um und der leere lokale Bereich entfällt. Es geht nichts verloren.
 *
 * Das passiert nicht, wenn es nicht eindeutig ist: mehrere „Persönlich“ im Konto,
 * mehrere lokal, oder Belege am lokalen Bereich (ihr Pfad nennt den Bereich).
 * Dann bleibt alles wie es ist und die Nutzerin kann die Bereiche selbst ordnen.
 *
 * Gibt zurück, ob umgezogen wurde.
 */
suspend fun mergeLocalPersonalIntoAccount(repo: Repository, backend: SyncBackend): Boolean {
    val store = repo.store
    val local = store.all(Table.HOUSEHOLDS).map(Household::of).filter { it.isPersonal && !it.isArchived }
    if (local.size != 1) return false
    val mine = local.single()

    val remote = backend.householdIds().filter { it != mine.id }.mapNotNull { id ->
        backend.rows(Table.HOUSEHOLDS, id, 0, backend.sequence(id))
            .lastOrNull { it.id() == id && it.str("deleted_at") == null }
    }.map(Household::of).filter { it.isPersonal && !it.isArchived }
    if (remote.size != 1 || backend.householdIds().contains(mine.id)) return false
    val target = remote.single().id

    if (store.all(Table.TRANSACTIONS, mine.id).any { it.str("receipt_path") != null }) return false

    store.transaction {
        for (table in Table.entries) {
            if (table == Table.HOUSEHOLDS) continue
            for (row in store.all(table, mine.id)) {
                store.put(table, row + ("household_id" to JsonPrimitive(target)))
            }
        }
        store.delete(Table.HOUSEHOLDS, mine.id)
    }
    return true
}
