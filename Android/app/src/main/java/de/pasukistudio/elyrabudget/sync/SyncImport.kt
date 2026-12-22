package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.RowStore
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.isDeleted
import de.pasukistudio.elyrabudget.data.str

/*
 * Ein Backup-Import bringt zurück, was seit der Sicherung gelöscht wurde (iOS `SyncImport`). Der Server lässt
 * Gelöschtes gelöscht, solange ein Upload nichts anderes sagt. Der Abgleichstand merkt sich deshalb, was die
 * Sicherung enthielt, und der nächste Upload sagt es für genau die Zeilen, die das Konto als gelöscht führt.
 */

/** Die Uhr des Geräts und die des Servers können etwas auseinanderliegen (Millisekunden). */
private const val CLOCK_TOLERANCE = 300_000L

/**
 * Vermerkt den gerade eingespielten Stand für alle Bereiche, die dieses Konto hier abgleicht. Die Bereiche selbst
 * fehlen im Vermerk: Der Abgleich löscht sie nie.
 */
fun SyncState.noteImport(store: RowStore, at: Long) {
    for (area in store.all(Table.HOUSEHOLDS)) {
        val known = households[area.id()]?.takeIf { !it.detached } ?: continue
        known.imported = Table.entries.filter { it != Table.HOUSEHOLDS }
            .flatMap { table -> store.all(table, area.id()).map { "${table.raw}/${it.id()}" } }
            .toSet()
        known.importedAt = at
    }
}

/**
 * Die eingespielten Zeilen dieses Bereichs, die das Konto vor dem Import gelöscht hat ("tabelle/zeile"). Für den
 * Server gelten sie wieder als neu. Auch in einem geteilten Bereich, egal wer sie gelöscht hat.
 */
internal suspend fun reviveImported(
    household: String,
    known: SyncState.HouseholdState,
    current: Map<Table, Map<String, Row>>,
    backend: SyncBackend,
): Set<String> {
    val imported = known.imported ?: return emptySet()
    val latest = (known.importedAt ?: return emptySet()) + CLOCK_TOLERANCE
    val upTo = backend.sequence(household)
    val revived = mutableSetOf<String>()
    for (table in Table.entries) {
        if (table == Table.HOUSEHOLDS) continue
        for (row in backend.rows(table, household, 0, upTo)) {
            val key = "${table.raw}/${row.id()}"
            if (!row.isDeleted() || key !in imported || current[table]?.containsKey(row.id()) != true) continue
            // Was erst nach dem Import gelöscht wurde, bleibt gelöscht.
            val deleted = F.instant(row.str("deleted_at")) ?: continue
            if (deleted.toEpochMilli() > latest) continue
            known.fingerprints.remove(key)
            known.versions.remove(key)
            known.changedAt.remove(key)
            // Die Datei ging mit der Löschung und wird neu gesendet.
            if (table == Table.TRANSACTIONS) known.receipts.remove(row.id())
            revived += key
        }
    }
    return revived
}
