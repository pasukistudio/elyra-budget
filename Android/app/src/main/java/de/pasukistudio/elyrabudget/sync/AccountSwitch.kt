package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.RowStore
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import java.io.File
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

/**
 * Anmeldung mit einem anderen Konto als dem, dem die Daten auf dem Gerät zuletzt
 * gehörten. Was für das alte Konto schon hochgeladen ist, liegt dort auf dem
 * Server und darf weichen. Was nicht hochgeladen war, ginge beim Leeren verloren:
 * Dann wird die Person gefragt, und vor dem Entfernen gibt es eine Sicherung.
 *
 * Das Konto wechselt wirklich nur beim Abmelden und Anmelden mit einem anderen
 * Konto. Konto löschen leert das Gerät absichtlich (die Person hat es bestätigt,
 * der Dialog sagt es) und läuft nicht hier durch.
 */
object AccountSwitch {
    enum class Verdict {
        /** Gleiches Konto oder Gerät ohne Besitzer: hier ist nichts zu entscheiden. */
        NOT_A_SWITCH,

        /** Anderes Konto, aber alles ist für das alte Konto hochgeladen: leeren ohne Frage. */
        CLEAR,

        /** Anderes Konto, und es gibt Ungesendetes: fragen, vorher sichern. */
        ASK,
    }

    data class Decision(val verdict: Verdict, val unsent: Int) {
        /** Vor dem Leeren muss eine Sicherung geschrieben sein. */
        val needsBackup: Boolean get() = verdict == Verdict.ASK
        /** Der Abgleich wartet auf die Antwort. */
        val holdsSync: Boolean get() = verdict == Verdict.ASK
    }

    /** Offene Frage an die Person: für welches Konto und wie viel auf dem Gerät noch nicht gesendet ist. */
    data class Question(val user: String, val unsent: Int)

    /**
     * Wie iOS (`AccountTakeover.isNeeded`) fragt es bei einem anderen Konto, sobald Daten auf dem Gerät
     * liegen und dieses Konto hier noch nie abgeglichen wurde ([knowsAccount] falsch) oder die Bereiche
     * hier einem anderen Konto gehören ([foreignAreas]). Ungesendetes fragt immer, es ginge sonst verloren.
     */
    fun decide(
        owner: String?, user: String, unsent: Int,
        hasLocalData: Boolean = unsent > 0, knowsAccount: Boolean = false, foreignAreas: Boolean = false,
    ): Decision = when {
        owner == null || owner == user -> Decision(Verdict.NOT_A_SWITCH, 0)
        unsent > 0 || (hasLocalData && (!knowsAccount || foreignAreas)) -> Decision(Verdict.ASK, unsent)
        else -> Decision(Verdict.CLEAR, 0)
    }

    /** Liegen Buchungen, Budgets, Fixkosten oder Sparziele auf dem Gerät (wie `hasLocalData` in iOS)? */
    fun hasLocalData(store: RowStore): Boolean =
        listOf(Table.TRANSACTIONS, Table.BUDGETS, Table.FIXED_COSTS, Table.INSTALLMENT_PLANS, Table.SAVINGS_GOALS).any { store.all(it).isNotEmpty() }

    /** Bereiche hier, die das bisherige Konto kennt und dieses nicht (wie `foreignAreas` in iOS). */
    fun foreignAreas(local: Set<String>, others: Set<String>, own: Set<String>): Set<String> =
        local.intersect(others) - own

    /**
     * Zeilen auf dem Gerät, die der Stand des alten Kontos nicht kennt oder deren
     * Inhalt sich seit dem letzten Abgleich geändert hat (gleiche Regel wie beim Hochladen).
     * Ein Bereich, den das alte Konto nie abgeglichen hat, zählt mit allem, was er enthält.
     * Ein Bereich, den die Person „auf diesem Gerät behalten“ hat, zählt ebenfalls mit allem: Nur hier liegt er noch.
     */
    fun unsentRows(store: RowStore, oldState: SyncState): Int {
        var count = 0
        for (household in store.all(Table.HOUSEHOLDS)) {
            val detached = oldState.households[household.id()]?.detached == true
            // Ein behaltener Bereich liegt nur noch auf diesem Gerät: Er zählt mit allem, was er enthält.
            val known = oldState.households[household.id()]?.takeUnless { detached }
            // Der leere Standardbereich ist keine Daten.
            val empty = Table.entries.filter { it != Table.HOUSEHOLDS }.all { store.all(it, household.id()).isEmpty() }
            val untouched = empty && Household.of(household).isPersonal(store.all(Table.HOUSEHOLDS).map(Household::of)) && known == null
            if (untouched) continue
            for (table in Table.entries) {
                val rows: List<Row> = if (table == Table.HOUSEHOLDS) listOf(household) else store.all(table, household.id())
                for (row in rows) {
                    if (known?.fingerprints?.get("${table.raw}/${row.id()}") != SyncEngine.fingerprint(row)) count++
                }
            }
        }
        return count
    }

    /** Liegt in diesem Bereich etwas, das noch nicht gesendet ist? */
    fun unsentIn(store: RowStore, known: SyncState.HouseholdState?, household: String): Boolean {
        val current = Table.entries.flatMap { table ->
            val rows = if (table == Table.HOUSEHOLDS) listOfNotNull(store.get(table, household)) else store.all(table, household)
            rows.map { "${table.raw}/${it.id()}" to it }
        }.toMap()
        val synced = known?.fingerprints.orEmpty()
        // Geändert oder neu, und was das Konto noch hat, hier aber gelöscht ist.
        return current.any { (key, row) -> synced[key] != SyncEngine.fingerprint(row) } || synced.keys.any { it !in current }
    }

    /** So viele Sicherungen vor dem Zurücksetzen bleiben liegen (wie in iOS). */
    const val BACKUPS_KEPT = 5

    private fun backups(directory: File): List<File> =
        directory.listFiles { f -> f.name.startsWith(BACKUP_PREFIX) && f.name.endsWith(".json") }?.toList().orEmpty()

    /**
     * Löscht die ältesten Sicherungen über [BACKUPS_KEPT] hinaus; fremde Dateien bleiben. Die Datei
     * [keep] (gerade geschrieben) bleibt immer liegen, auch wenn ihr Name wegen einer zurückgestellten
     * Uhr oder anderen Zeitzone vor älteren Dateien einsortiert wird.
     */
    fun pruneBackups(directory: File, keep: File? = null) {
        val others = backups(directory).filter { it.name != keep?.name }.sortedByDescending { it.name }
        val room = if (keep != null && keep.exists()) BACKUPS_KEPT - 1 else BACKUPS_KEPT
        others.drop(room).forEach { it.delete() }
    }

    /** Die zuletzt geschriebene Sicherung, falls es eine gibt. */
    fun latestBackup(directory: File): File? =
        backups(directory).maxWithOrNull(compareBy<File>({ it.lastModified() }, { it.name }))

    private const val BACKUP_PREFIX = "ElyraBudget-vor-Zuruecksetzen-"

    /**
     * Leert das Gerät für ein anderes Konto: Zeilen, Belege und (in [forgetSyncStates]) der Abgleichstand
     * der beteiligten Konten. Bleibt der Stand stehen, hält der Abgleich Bereiche für „schon bekannt, lokal
     * bewusst gelöscht“, sobald die Person zu diesem Konto zurückkehrt, und holt sie nie wieder.
     */
    fun clearDevice(clearStore: () -> Unit, clearReceipts: () -> Unit, forgetSyncStates: () -> Unit) {
        clearStore()
        clearReceipts()
        forgetSyncStates()
    }

    /** Name der Sicherungsdatei vor dem Zurücksetzen. */
    fun backupName(now: LocalDateTime): String =
        BACKUP_PREFIX + now.format(DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss")) + ".json"

    /**
     * Schreibt die Sicherung; gibt die Datei zurück. Scheitert das Schreiben, wirft es,
     * und der Aufrufer entfernt nichts.
     */
    fun writeBackup(directory: File, now: LocalDateTime, data: ByteArray): File {
        check(directory.isDirectory || directory.mkdirs()) { Texts.s(R.string.sync_backup_dir_failed) }
        val file = File(directory, backupName(now))
        val temp = File(directory, file.name + ".tmp")
        temp.writeBytes(data)
        check(temp.renameTo(file)) { Texts.s(R.string.sync_backup_write_failed) }
        check(file.length() == data.size.toLong()) { Texts.s(R.string.sync_backup_incomplete) }
        pruneBackups(directory, keep = file)
        return file
    }
}
