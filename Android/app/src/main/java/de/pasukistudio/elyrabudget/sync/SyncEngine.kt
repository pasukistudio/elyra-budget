package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.BudgetLimits
import de.pasukistudio.elyrabudget.data.BudgetPauses
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.RowStore
import de.pasukistudio.elyrabudget.data.Skipped
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.bool
import de.pasukistudio.elyrabudget.data.budgetArchiveStandIn
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.int
import de.pasukistudio.elyrabudget.data.isDeleted
import de.pasukistudio.elyrabudget.data.str
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import java.math.BigDecimal
import java.math.RoundingMode
import java.security.MessageDigest
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId

/**
 * Gleicht die lokalen Zeilen mit dem Server ab, so wie `SyncEngine` in der
 * iOS-App: Fingerabdrücke zeigen, was sich lokal geändert hat, ein Zähler je
 * Haushalt zeigt, was auf dem Server neu ist. Belege (Dateien) gleicht diese
 * Version noch nicht ab; der Pfad in der Zeile bleibt aber unverändert.
 */
class SyncEngine(
    private val store: RowStore,
    private val backend: SyncBackend,
    private val settings: SettingsSource,
    private val files: ReceiptFiles,
    private var state: SyncState,
    /** Die Uhr des Geräts; nur dafür, wann eine lokale Änderung entstand. */
    private val now: () -> Instant = { Instant.now() },
    private val saveState: (SyncState) -> Unit,
) {
    /** Konto-Einstellungen, wie die App sie hält. */
    interface SettingsSource {
        /** Aktuelle Werte; null, wenn es auf dem Gerät noch nichts gibt. */
        fun read(table: AccountTable): Map<String, String>?
        fun isDefault(table: AccountTable, values: Map<String, String>): Boolean
        fun write(table: AccountTable, values: Map<String, String>)
        /** Die Voreinstellungen je Spalte; leer, wenn die Quelle keine nennt. */
        fun untouched(table: AccountTable): Map<String, String> = emptyMap()
    }

    val currentState: SyncState get() = state

    suspend fun sync(): SyncReport {
        val report = SyncReport()
        // Vor jedem Netzzugriff, damit eine Änderung ohne Verbindung datiert ist.
        runCatching { noteChanges() }
        val remote = backend.householdIds()
        adoptAccountPersonalAfterImport(remote)
        val local = store.all(Table.HOUSEHOLDS).map { it.id() }

        for (id in (local.toSet() + remote.toSet())) {
            val isLocal = id in local
            var known = state.households[id]
            // Ein neu geholter Bereich kommt mit Standardwerten für Reihenfolge und Währung an. Was früher gemerkt
            // wurde, ließe sie wie eine Änderung hier aussehen und schickte sie an alle (#546).
            if (!isLocal && id in remote && (known == null || known.pullFirst)) {
                state.areaPrefs?.remove(id)
                state.areaCurrencies?.remove(id)
            }
            if (known?.detached == true) {
                // Behalten, aber nicht abgeglichen; kehrt der Bereich ins Konto zurück, beginnt es von vorn.
                if (id !in remote) continue
                state.households.remove(id)
                known = null
            }
            // „Zuerst holen“: wie ein erster Kontakt. Klappt schon das Holen nicht, bleibt der alte Stand.
            val before = known?.takeIf { it.pullFirst }
            if (before != null) {
                state.households.remove(id)
                known = null
            }
            var fetched = false
            // Was seit dem Wechsel geändert wurde, lässt sich vom Rest unterscheiden.
            val restarting = before?.switched?.takeIf { isLocal }?.let { switched ->
                SyncState.HouseholdState(
                    fingerprints = switched.toMutableMap(),
                    receipts = before.switchedReceipts.orEmpty().toMutableMap(),
                    versions = before.versions.toMutableMap(),
                    unsendable = before.unsendable.toMutableSet(),
                )
            }
            // Nur auf dem Server und schon einmal abgeglichen, lokal weg: bewusst
            // nicht wiederherstellen, ganze Bereiche löscht der Abgleich nie.
            if (!isLocal && known != null) continue
            if (known != null && id !in remote) {
                report.lostAreas += LostArea(id, store.get(Table.HOUSEHOLDS, id)?.str("name") ?: Texts.s(R.string.sync_unknown))
                continue
            }
            try {
                if (known == null) {
                    // Erster Kontakt: erst die Zeilen des Servers holen, damit ein
                    // veralteter lokaler Stand sie nicht überschreibt.
                    if (id in remote) {
                        // Ein Import vor diesem Holen gilt weiter, sonst nähme es Zurückgeholtes gleich wieder weg.
                        val start = restarting ?: before?.imported?.let { SyncState.HouseholdState() }
                        start?.let {
                            it.imported = before?.imported
                            it.importedAt = before?.importedAt
                            state.households[id] = it
                        }
                        val revived = start?.let { reviveImported(id, it, rowsOf(id), backend) }.orEmpty()
                        pull(id, report, afterSwitch = restarting != null, spared = revived)
                        fetched = true
                        push(id, true, report, revived)
                    } else {
                        push(id, false, report)
                    }
                } else {
                    fetchBudgetEnds(id, known)
                    push(id, true, report, reviveImported(id, known, rowsOf(id), backend))
                }
                // Gesendet; ab jetzt zählt eine Löschung wieder.
                state.households[id]?.takeIf { it.imported != null }?.let {
                    it.imported = null
                    it.importedAt = null
                    saveState(state)
                }
                pull(id, report)
                // Wie in iOS kommen die Belege mit dem Abgleich aufs Gerät, nicht erst beim Öffnen.
                fetchMissingReceipts(store, backend, files, id)
            } catch (error: CancellationException) {
                if (before != null && !fetched) keep(id, before)
                throw error
            } catch (error: TooManyDeletions) {
                report.heldDeletions += HeldDeletions(id, error.name, error.count)
                report.failedAreas += id
                report.problems += error.message ?: ""
            } catch (error: Exception) {
                if (before != null && !fetched) keep(id, before)
                val paused = pauseBehind(error, id)
                if (paused != null) {
                    report.pausedAreas[id] = paused
                    continue
                }
                // Ein fehlschlagender Bereich hält die anderen nicht auf.
                report.failedAreas += id
                val name = store.get(Table.HOUSEHOLDS, id)?.str("name") ?: Texts.s(R.string.sync_unknown)
                report.problems += Texts.s(R.string.sync_problem_area, name, error.message ?: error.javaClass.simpleName)
            }
        }
        try {
            syncAreaPrefs(remote)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            report.problems += Texts.s(R.string.sync_problem_area_order, error.message ?: error.javaClass.simpleName)
        }
        try {
            syncAreaCurrencies(remote)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            report.problems += Texts.s(R.string.currency_problem_sync, error.message ?: error.javaClass.simpleName)
        }
        try {
            syncLimitHistories(report.pausedAreas.keys)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            report.problems += Texts.s(R.string.sync_problem_limit_history, error.message ?: error.javaClass.simpleName)
        }
        try {
            syncSettings()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            report.problems += Texts.s(R.string.sync_problem_settings, error.message ?: error.javaClass.simpleName)
        }
        return report
    }

    /**
     * Der Stand des Bereichs, wenn dieser Fehler von seiner Pause kommt. Das weiß nur der Server: Eine
     * Ablehnung, obwohl das Konto abgleichen darf, ist ein echter Fehler.
     */
    private suspend fun pauseBehind(error: Exception, household: String): SharingStatus? {
        if (!error.isAccessRefusal) return null
        return try {
            backend.sharingStatus(household)?.takeIf { !it.canSync }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            null
        }
    }

    private fun keep(household: String, before: SyncState.HouseholdState) {
        state.households[household] = before
        saveState(state)
    }

    /**
     * Datiert die lokalen Änderungen, ohne den Server zu fragen, etwa gleich nach
     * dem Speichern bei ausgeschaltetem „Automatisch abgleichen“. Sonst bekäme eine
     * Änderung erst beim Abgleich von Hand ein Datum, und eine ältere Änderung
     * würde eine neuere von einem anderen Gerät überschreiben.
     */
    fun noteChanges() {
        var touched = false
        for ((household, known) in state.households) {
            if (known.detached || known.pullFirst) continue
            val current = rowsOf(household)
            for ((key, synced) in known.fingerprints.toMap()) {
                val parts = key.split("/")
                if (parts.size != 2) continue
                val table = Table.from(parts[0]) ?: continue
                val row = current[table]?.get(parts[1]) ?: continue
                if (fingerprint(row) != synced) {
                    if (key !in known.changedAt) { known.changedAt[key] = now().toEpochMilli(); touched = true }
                } else if (known.changedAt.remove(key) != null) {
                    // Zurück bei dem, was der Server hat.
                    touched = true
                }
            }
        }
        if (touched) saveState(state)
    }

    /** Zeilen, deren Änderung hier älter ist als die Fassung auf dem Server. */
    private suspend fun supersededByServer(
        table: Table,
        changed: Map<String, Row>,
        known: SyncState.HouseholdState,
    ): List<String> {
        // Neue Zeilen haben auf dem Server nichts, gegen das sie verlieren.
        val candidates = changed.keys.filter { known.fingerprints["${table.raw}/$it"] != null }.sorted()
        if (candidates.isEmpty()) return emptyList()
        val server = backend.versions(candidates, table)
        return candidates.filter { rowKey ->
            val key = "${table.raw}/$rowKey"
            serverWins(known.versions[key], server[rowKey], known.changedAt[key]?.let(Instant::ofEpochMilli))
        }
    }

    // MARK: - Hochladen

    /**
     * Wann ein ohne Datum archiviertes Budget spätestens noch in Gebrauch war: seine letzte Buchung, sonst
     * seine Anlagezeit. Fehlt beides, ein Datum vor allem anderen; so zählt es wie bisher nur in Monaten
     * mit Buchungen.
     */
    private fun archiveStandIn(budget: Row, transactions: Collection<Row>): Instant =
        budgetArchiveStandIn(budget, transactions, now())

    private fun rowsOf(household: String): Map<Table, Map<String, Row>> =
        Table.entries.associateWith { table ->
            if (table == Table.HOUSEHOLDS) {
                listOfNotNull(store.get(Table.HOUSEHOLDS, household))
            } else {
                store.all(table, household)
            }.associateBy { it.id() }
        }

    /**
     * Holt [BUDGET_END_COLUMNS] einmal für alle Budgets, die vor diesen Spalten abgeglichen wurden: Der Zähler steht
     * schon hinter ihnen. Vor dem Hochladen, damit eine Änderung hier die Lücken anderer Geräte ergänzt statt ersetzt.
     * Nur diese Spalten; alles andere regelt der gewöhnliche Abgleich.
     */
    private suspend fun fetchBudgetEnds(household: String, known: SyncState.HouseholdState) {
        if (known.hasBudgetEnds) return
        val rows = backend.rows(Table.BUDGETS, household, 0, backend.sequence(household))
        // Ohne die Spalten auf dem Server beim nächsten Mal wieder fragen.
        if (!rows.all { row -> BUDGET_END_COLUMNS.all(row::containsKey) }) return
        store.transaction {
            for (row in rows) {
                if (row.isDeleted()) continue
                val local = store.get(Table.BUDGETS, row.id()) ?: continue
                val key = "${Table.BUDGETS.raw}/${row.id()}"
                val synced = known.fingerprints[key] == fingerprint(local)
                val full = local +
                    (PAUSED_PERIODS to F.s(BudgetPauses.merging(row.str(PAUSED_PERIODS).orEmpty(), local.str(PAUSED_PERIODS).orEmpty()))) +
                    (IS_HIDDEN to F.b(local.bool(IS_HIDDEN) ?: row.bool(IS_HIDDEN) ?: false))
                store.put(Table.BUDGETS, full)
                if (synced) known.fingerprints[key] = fingerprint(full)
            }
        }
        known.hasBudgetEnds = true
        saveState(state)
    }

    /** [revived]: Zeilen ("tabelle/zeile"), die ein Backup-Import zurückholt, siehe [reviveImported]. */
    private suspend fun push(household: String, existsRemotely: Boolean, report: SyncReport, revived: Set<String> = emptySet()) {
        val current = rowsOf(household)
        val known = state.households.getOrPut(household) { SyncState.HouseholdState() }

        // Gelöscht: Zeilen, die dieses Gerät schon abgeglichen hat und nicht mehr hat.
        val deletions = mutableMapOf<Table, MutableList<String>>()
        for (key in known.fingerprints.keys) {
            val parts = key.split("/")
            if (parts.size != 2) continue
            val table = Table.from(parts[0]) ?: continue
            if (current[table]?.get(parts[1]) == null) deletions.getOrPut(table) { mutableListOf() } += parts[1]
        }
        val deletionCount = deletions.values.sumOf { it.size }
        // Ein leerer oder halb geladener Speicher darf den Server nicht leeren.
        if (holdsDeletions(deletionCount, known.fingerprints.size, known.allowedDeletions)) {
            throw TooManyDeletions(household, store.get(Table.HOUSEHOLDS, household)?.str("name") ?: "", deletionCount)
        }

        // In einer Pause lehnt `household_seq` ab. Gefragt wird, bevor etwas gesendet oder
        // als gesendet gemerkt wird: ein pausierter Bereich bleibt, wie er ist.
        val hasChanges = Table.entries.any { table ->
            current[table].orEmpty().any { (rowKey, row) -> known.fingerprints["${table.raw}/$rowKey"] != fingerprint(row) }
        }
        if (existsRemotely && (deletionCount > 0 || hasChanges)) backend.sequence(household)

        var exists = existsRemotely
        for (table in Table.entries) {
            val pending = (current[table] ?: emptyMap()).filter { (rowKey, row) ->
                known.fingerprints["${table.raw}/$rowKey"] != fingerprint(row)
            }
            if (pending.isEmpty()) continue
            // Eine neuere Fassung auf dem Server ersetzt keine ältere Änderung. Die Zeile
            // gilt als abgeglichen, das Herunterladen holt die des Servers.
            val superseded = supersededByServer(table, pending, known)
            for (rowKey in superseded) {
                val key = "${table.raw}/$rowKey"
                known.fingerprints[key] = fingerprint(pending.getValue(rowKey))
                known.changedAt.remove(key)
                report.supersededLocally++
            }
            if (superseded.isNotEmpty()) saveState(state)
            val changed = pending - superseded.toSet()
            if (changed.isEmpty()) continue
            val outgoing = changed.mapValues { it.value.toMutableMap() }.toMutableMap()
            // created_at geht nur mit, wenn es einen Wert gibt: null verletzte die Spalte des Servers (not null, Vorgabe now()).
            outgoing.values.forEach { row -> if (row.containsKey("created_at") && row.str("created_at") == null) row.remove("created_at") }
            if (table.keepsCreationLocal) outgoing.values.forEach { it.remove("created_at") }
            // Das Archivdatum geht nur mit, wenn es eines gibt, damit ein Gerät ohne Datum es nie leert.
            // Beim Wiederherstellen leert es der Server selbst.
            // Ausnahme: Ein Budget, das der Server noch nicht kennt und das ohne Datum archiviert wurde (vor dem
            // Update), bekäme dort „jetzt“ und zählte in allen Monaten bis heute. Es geht mit einem Ersatz hoch.
            if (table == Table.BUDGETS) {
                // Beide sind auf dem Server `not null`; was hier noch nicht geholt ist, geht nicht mit.
                for (row in outgoing.values) BUDGET_END_COLUMNS.forEach { if (row[it] == null || row[it] == JsonNull) row.remove(it) }
                for ((rowKey, row) in outgoing) {
                    val archived = row.bool("is_archived") == true
                    if (archived && row.str(ARCHIVE_DATE) != null) continue
                    if (archived && known.fingerprints["${table.raw}/$rowKey"] == null) {
                        row[ARCHIVE_DATE] = F.timestamp(archiveStandIn(changed.getValue(rowKey), current[Table.TRANSACTIONS].orEmpty().values))
                    } else {
                        row.remove(ARCHIVE_DATE)
                    }
                }
            }
            // Nur Budgets, die der Server schon hat: Bei einem neuen kommt kein Trigger zuvor.
            if (table == Table.BUDGETS) {
                sendHistoriesOfNewLimits(changed.filterKeys { known.fingerprints["${table.raw}/$it"] != null }.values)
            }
            // Der Verlauf der Limits geht nie mit dem Budget, siehe `syncLimitHistories`.
            if (table == Table.BUDGETS) outgoing.values.forEach { it.remove(BudgetLimits.COLUMN) }
            // Ein Sparziel kann auf dem Server nur auf eine Fixkoste zeigen, nicht auf eine Ratenzahlung.
            if (table == Table.SAVINGS_GOALS) {
                outgoing.values.forEach { row ->
                    val cost = row.str("fixed_cost_id")
                    if (cost != null && current[Table.INSTALLMENT_PLANS]?.containsKey(cost.lowercase()) == true) row["fixed_cost_id"] = JsonNull
                }
            }
            // Die Wahl der Person (Reihenfolge, Archiv) geht über user_area_prefs, nicht mit dem Bereich.
            // Die Währung schreibt nur der Besitzer, in einem eigenen Schritt; der normale Weg sendet sie nie.
            if (table == Table.HOUSEHOLDS) outgoing.values.forEach { row -> (PERSONAL_AREA_COLUMNS + CURRENCY_COLUMN).forEach(row::remove) }
            val obsoleteFiles = mutableListOf<String>()
            if (table == Table.TRANSACTIONS) {
                uploadReceipts(household, outgoing, known, report)
                for ((rowKey, row) in outgoing) {
                    if (!row.containsKey(ReceiptPath.COLUMN)) continue
                    val path = row.str(ReceiptPath.COLUMN)
                    val old = known.receipts[rowKey]
                    if (old != null && old != path) obsoleteFiles += old
                    if (path != null) known.receipts[rowKey] = path else known.receipts.remove(rowKey)
                }
            }
            // Dieselbe ID kann schon einmal gelöscht worden sein. Was die Person neu
            // macht, muss das sagen, sonst bleibt es auf dem Server gelöscht.
            for (rowKey in outgoing.keys.toList()) {
                if (known.fingerprints["${table.raw}/$rowKey"] != null) continue
                if ("${table.raw}/$rowKey" !in revived && !isMadeByHand(rowKey, table, current)) continue
                outgoing.getValue(rowKey)["deleted_at"] = JsonNull
                // Die alte Datei ging mit der Löschung.
                if (table == Table.TRANSACTIONS && !outgoing.getValue(rowKey).containsKey(ReceiptPath.COLUMN)) {
                    outgoing.getValue(rowKey)[ReceiptPath.COLUMN] = JsonNull
                }
            }
            val rows: List<Row> = outgoing.entries.sortedBy { it.key }.map { it.value }
            if (table == Table.HOUSEHOLDS && !exists) {
                // Die Währung wird beim Anlegen gewählt; spätere Änderungen gehen über `syncAreaCurrencies`.
                val first = changed.getValue(rows[0].id())
                backend.createHousehold(rows[0] + (CURRENCY_COLUMN to F.s(first.str(CURRENCY_COLUMN) ?: Currencies.DEFAULT)))
                exists = true
            } else {
                // Eine Anfrage darf keine Zeilen mit verschiedenen Spalten mischen,
                // sonst würden fehlende als leer geschrieben.
                // Große Mengen gehen in Portionen, jede fertige wird gemerkt.
                for (batch in rows.groupBy { it.keys }.values) {
                    for (portion in batch.chunked(UPLOAD_PORTION)) {
                        backend.upsert(portion, table)
                        for (row in portion) {
                            val rowKey = row.id()
                            known.fingerprints["${table.raw}/$rowKey"] = fingerprint(changed.getValue(rowKey))
                            known.changedAt.remove("${table.raw}/$rowKey")
                        }
                        saveState(state)
                    }
                }
            }
            // Eine übrig gebliebene Datei schadet nicht, ein Fehler hier darf also scheitern.
            if (obsoleteFiles.isNotEmpty()) runCatching { backend.deleteReceipts(obsoleteFiles) }
            for ((rowKey, row) in changed) {
                known.fingerprints["${table.raw}/$rowKey"] = fingerprint(row)
                known.changedAt.remove("${table.raw}/$rowKey")
            }
            report.uploaded += rows.size
            // Jeden fertigen Schritt merken, ein Abbruch lässt sich wiederholen.
            saveState(state)
        }

        for (table in Table.entries.reversed()) {
            val rowKeys = deletions[table]?.takeIf { it.isNotEmpty() } ?: continue
            // Die IDs stehen in der Anfrage, also in Portionen; jede fertige wird gemerkt.
            for (portion in rowKeys.sorted().chunked(DELETION_PORTION)) {
                backend.markDeleted(portion, table)
                // In einer Pause ändert der Server nichts und sagt es nicht. Nur in einem
                // offenen Bereich gilt die Löschung als gesendet.
                backend.sequence(household)
                for (rowKey in portion) {
                    known.fingerprints.remove("${table.raw}/$rowKey")
                    known.versions.remove("${table.raw}/$rowKey")
                    known.changedAt.remove("${table.raw}/$rowKey")
                }
                report.deletedRemotely += portion.size
                if (table == Table.TRANSACTIONS) {
                    val gone = portion.mapNotNull { known.receipts.remove(it) }
                    if (gone.isNotEmpty()) runCatching { backend.deleteReceipts(gone) }
                }
                saveState(state)
            }
        }
        // Eine Bestätigung vieler Löschungen ist mit ihrem Durchgang verbraucht.
        known.allowedDeletions = null
        saveState(state)
    }

    /**
     * Legt die Dateien auf den Server, bevor die Zeilen auf sie zeigen. Eine Zeile
     * nennt den Beleg nur, wenn es etwas zu sagen gibt: Ein Gerät ohne den Beleg
     * entfernt ihn nicht bei anderen.
     */
    private suspend fun uploadReceipts(
        household: String,
        rows: MutableMap<String, MutableMap<String, kotlinx.serialization.json.JsonElement>>,
        known: SyncState.HouseholdState,
        report: SyncReport,
    ) {
        for ((rowKey, row) in rows) {
            val path = row.str(ReceiptPath.COLUMN)
            if (path == null) {
                // Hatte der Server einen und er fehlt hier, geht null mit; sonst bleibt die Spalte weg.
                if (known.receipts[rowKey] == null) row.remove(ReceiptPath.COLUMN)
                continue
            }
            if (known.receipts[rowKey] == path) continue
            val data = if (path in known.unsendable) null else files.read(path)
            if (data != null && data.size <= ReceiptPath.SIZE_LIMIT) {
                try {
                    backend.uploadReceipt(data, path)
                    continue
                } catch (_: ReceiptRefused) {
                    // Eine Pause lehnt jede Datei ab; diese darf dafür nicht aufgegeben werden.
                    backend.sequence(household)
                    // Die Buchung muss trotzdem ankommen.
                }
            }
            // Zu groß, abgelehnt oder weg: die Zeile geht ohne.
            row.remove(ReceiptPath.COLUMN)
            if (known.unsendable.add(path) && data != null) report.skippedReceipts++
        }
    }

    /**
     * Einträge, deren ID nicht vom Zeitpunkt abhängt und die nur eine Person neu
     * anlegt: das Monatsbudget und eine von Hand gebuchte Fixkosten-Buchung.
     * Automatische Buchungen müssen gelöscht bleiben.
     */
    private fun isMadeByHand(rowKey: String, table: Table, rows: Map<Table, Map<String, Row>>): Boolean {
        fun bookedByHand(row: Row?) = row?.bool("fixed_cost_booking_automatic") == false
        return when (table) {
            Table.ALLOCATIONS -> true
            Table.TRANSACTIONS -> bookedByHand(rows[table]?.get(rowKey))
            Table.CONTRIBUTIONS -> {
                val transaction = rows[table]?.get(rowKey)?.str("transaction_id") ?: return false
                bookedByHand(rows[Table.TRANSACTIONS]?.get(transaction))
            }
            else -> false
        }
    }

    // MARK: - Herunterladen

    /** [spared]: Zeilen, deren Löschung hier nicht mehr gilt, weil der folgende Upload sie zurückholt. */
    private suspend fun pull(household: String, report: SyncReport, afterSwitch: Boolean = false, spared: Set<String> = emptySet()) {
        val known = state.households.getOrPut(household) { SyncState.HouseholdState() }
        val upTo = backend.sequence(household)
        val lacksArchiveDates = !known.hasArchiveDates
        // Wer vor den Ratenzahlungen abgeglichen hat, steht mit dem Zähler schon hinter deren Zeilen.
        val lacksPlans = !known.hasPlans
        if (upTo <= known.cursor && !lacksArchiveDates && !lacksPlans) return

        val incoming = Table.entries.associateWith {
            val fromStart = (it == Table.BUDGETS && lacksArchiveDates) || (it == Table.INSTALLMENT_PLANS && lacksPlans)
            backend.rows(it, household, if (fromStart) 0 else known.cursor, upTo)
                .filterNot { row -> row.isDeleted() && "${it.raw}/${row.id()}" in spared }
        }

        // Lokal geänderte oder gelöschte Zeilen überschreibt der Abgleich nicht, der
        // nächste Upload schickt sie. Eine Löschung vom Server gewinnt.
        store.transaction {
            val before = rowsOf(household)
            fun hasLocalChange(table: Table, row: Row): Boolean {
                val synced = known.fingerprints["${table.raw}/${row.id()}"] ?: return false
                val key = "${table.raw}/${row.id()}"
                val local = before[table]?.get(row.id()) ?: return true
                if (fingerprint(local) == synced) return false
                // Gleich nach einem Wechsel hat noch kein Upload gefragt, ob jemand anderes die Zeile
                // inzwischen geändert hat; dann gilt dessen Stand.
                if (afterSwitch) {
                    if (!isUnchanged(row, known.versions[key])) {
                        report.supersededLocally++
                        return false
                    }
                    // Jetzt datiert: Scheitert der Upload, gewinnt eine spätere Änderung anderer trotzdem.
                    known.changedAt.putIfAbsent(key, now().toEpochMilli())
                }
                return true
            }
            for (table in Table.entries) {
                for (row in incoming.getValue(table)) {
                    if (row.isDeleted() || hasLocalChange(table, row)) continue
                    var clean = clean(table, row)
                    if (table.keepsCreationLocal) {
                        before[table]?.get(row.id())?.get("created_at")?.takeIf { it != JsonNull }?.let { clean = clean + ("created_at" to it) }
                    }
                    if (table == Table.BUDGETS) {
                        // Ein Server ohne die Spalten: Es bleibt, was das Gerät hat.
                        for (column in BUDGET_END_COLUMNS) {
                            if (!row.containsKey(column)) clean = clean + (column to (before[table]?.get(row.id())?.get(column) ?: JsonNull))
                        }
                        clean = clean + (BudgetLimits.COLUMN to F.s(historyAfterPull(before[table]?.get(row.id()), row)))
                    }
                    if (table == Table.HOUSEHOLDS) {
                        // Reihenfolge und Archiv bleiben, wie die Person sie hier gewählt hat; neu ist beides ungesetzt.
                        val mine = before[table]?.get(row.id())
                        clean = clean + ("sort_order" to (mine?.get("sort_order") ?: F.i(0))) + ("is_archived" to (mine?.get("is_archived") ?: F.b(false)))
                        // Die Währung kommt nur über `syncAreaCurrencies`; hier bleibt, was das Gerät hat.
                        mine?.get(CURRENCY_COLUMN)?.takeIf { it != JsonNull }?.let { clean = clean + (CURRENCY_COLUMN to it) }
                    }
                    if (table == Table.TRANSACTIONS) {
                        // Nur eine Datei im Ordner dieser Buchung gilt; sonst läuft die Zeile ohne Beleg weiter.
                        val path = clean.str(ReceiptPath.COLUMN)
                        if (path != null && !ReceiptPath.belongs(path, household, row.id())) {
                            clean = clean + (ReceiptPath.COLUMN to JsonNull)
                        }
                    }
                    // Ein Beleg, den der Server nicht genommen hat (abgelehnt, Speicher voll), bleibt auf
                    // diesem Gerät. Hatte der Server einen und jetzt keinen, wurde er anderswo entfernt.
                    val serverReceipt = if (table == Table.TRANSACTIONS) clean.str(ReceiptPath.COLUMN) else null
                    if (table == Table.TRANSACTIONS && row.str(ReceiptPath.COLUMN) == null && known.receipts[row.id()] == null) {
                        before[table]?.get(row.id())?.str(ReceiptPath.COLUMN)?.takeIf { it in known.unsendable }
                            ?.let { clean = clean + (ReceiptPath.COLUMN to F.s(it)) }
                    }
                    store.put(table, clean)
                    // Was gespeichert ist, gilt als abgeglichen und geht nicht zurück.
                    known.fingerprints["${table.raw}/${row.id()}"] = fingerprint(clean)
                    row.str("updated_at")?.let { known.versions["${table.raw}/${row.id()}"] = it }
                    if (table == Table.TRANSACTIONS) {
                        if (serverReceipt != null) known.receipts[row.id()] = serverReceipt else known.receipts.remove(row.id())
                    }
                }
            }
            // Automatisch gebuchte Raten, die ein anderes Gerät gelöscht hat. Eine App ohne Ratenzahlung merkt
            // dabei keinen übersprungenen Termin.
            val deletedRates = incoming.getValue(Table.TRANSACTIONS).filter { it.isDeleted() }.mapNotNull { gone ->
                val local = before[Table.TRANSACTIONS]?.get(gone.id()) ?: return@mapNotNull null
                if (local.bool("fixed_cost_booking_automatic") != true) return@mapNotNull null
                val plan = local.str("fixed_cost_id")?.lowercase() ?: return@mapNotNull null
                val day = F.date(local.str("fixed_cost_occurrence_date")) ?: return@mapNotNull null
                plan to day
            }
            for (table in Table.entries.reversed()) {
                for (row in incoming.getValue(table)) {
                    if (!row.isDeleted()) continue
                    // Ganze Bereiche entfernt der Abgleich nie.
                    if (table != Table.HOUSEHOLDS) store.delete(table, row.id())
                    known.fingerprints.remove("${table.raw}/${row.id()}")
                    known.versions.remove("${table.raw}/${row.id()}")
                    known.changedAt.remove("${table.raw}/${row.id()}")
                    if (table == Table.TRANSACTIONS) known.receipts.remove(row.id())
                }
            }
            // Nach den Fingerabdrücken, damit der nächste Upload die geänderte Ratenzahlung schickt.
            for ((id, day) in deletedRates) {
                val plan = store.get(Table.INSTALLMENT_PLANS, id) ?: continue
                val skipped = plan.str("skipped_occurrences").orEmpty()
                if (!Skipped.contains(skipped, day)) {
                    store.put(Table.INSTALLMENT_PLANS, plan + ("skipped_occurrences" to F.s(Skipped.adding(skipped, day))))
                }
            }
        }
        report.received += incoming.values.sumOf { it.size }
        // Ohne die Spalte auf dem Server beim nächsten Mal wieder fragen.
        known.hasArchiveDates = incoming.getValue(Table.BUDGETS).all { it.containsKey(ARCHIVE_DATE) }
        known.hasPlans = true
        // Beim ersten Kontakt kommen alle Budgets, da braucht es kein eigenes Holen mehr.
        if (known.cursor == 0L) known.hasBudgetEnds = incoming.getValue(Table.BUDGETS).all { row -> BUDGET_END_COLUMNS.all(row::containsKey) }
        known.cursor = upTo
        saveState(state)
    }

    /** Nur die Spalten, die die App kennt; Server-Felder bleiben draußen. */
    private fun clean(table: Table, row: Row): Row =
        table.columns.associateWith { row[it] ?: JsonNull }

    // MARK: - Reihenfolge und Archiv je Person

    /**
     * Wie `syncAreaPrefs` in iOS: Eine Änderung hier seit dem letzten Abgleich gewinnt, sonst gilt der Wert
     * im Konto, auch beim ersten Kontakt. Standardwerte werden nie als Erstes hochgeladen, damit ein neues
     * Gerät nicht die Wahl eines anderen ersetzt. Fehlt die Tabelle, bleibt alles auf dem Gerät.
     */
    private suspend fun syncAreaPrefs(remote: List<String>) {
        state.areaPrefsRetry?.let { if (now().toEpochMilli() < it) return }
        val rows = backend.areaPrefs()
        if (rows == null) {
            state.areaPrefsRetry = now().toEpochMilli() + AREA_PREFS_PAUSE
            saveState(state)
            return
        }
        state.areaPrefsRetry = null
        val theirs = rows.mapNotNull { row ->
            val household = row.str("household_id")?.lowercase() ?: return@mapNotNull null
            val order = row.int("sort_order") ?: return@mapNotNull null
            val archived = row.bool("is_archived") ?: return@mapNotNull null
            household to AreaPref(order, archived)
        }.toMap()

        val known = state.areaPrefs ?: mutableMapOf()
        val outgoing = mutableListOf<Pair<String, AreaPref>>()
        for (household in store.all(Table.HOUSEHOLDS)) {
            val key = household.id()
            val synced = state.households[key]
            if (key !in remote || synced == null || synced.detached || synced.pullFirst) continue
            val local = AreaPref(household.int("sort_order") ?: 0, household.bool("is_archived") ?: false)
            val last = known[key]
            val server = theirs[key]
            if (last != null && local != last) {
                outgoing += key to local
            } else if (server != null && server != last) {
                if (local != server) {
                    store.put(Table.HOUSEHOLDS, household + ("sort_order" to F.i(server.sortOrder)) + ("is_archived" to F.b(server.isArchived)))
                }
                known[key] = server
            } else if (server == null && last == null && local != AreaPref.UNSET) {
                outgoing += key to local
            }
        }
        if (outgoing.isNotEmpty()) {
            val sent = outgoing.map { (key, pref) ->
                mapOf<String, JsonElement>(
                    "household_id" to F.s(key), "sort_order" to F.i(pref.sortOrder), "is_archived" to F.b(pref.isArchived),
                )
            }
            if (!backend.saveAreaPrefs(sent)) {
                state.areaPrefsRetry = now().toEpochMilli() + AREA_PREFS_PAUSE
                saveState(state)
                return
            }
            for ((key, pref) in outgoing) known[key] = pref
        }
        state.areaPrefs = known
        saveState(state)
    }

    // MARK: - Währung je Bereich

    /**
     * Wie `syncAreaCurrencies` in iOS. Die Währung eines Bereichs gehört dem Bereich, und nur sein Besitzer darf
     * sie ändern. Sie reist nicht mit den anderen Spalten: Ein Mitglied darf sie nie senden, und ein Server ohne
     * die Spalte darf den Upload von allem anderen nicht stören.
     *
     * Eine Änderung hier seit dem letzten Abgleich wird gesendet; lehnt der Server sie ab (Mitglied), gilt der Wert
     * des Bereichs. Sonst gilt der Wert des Bereichs. Beim ersten Kontakt wird eine hier gewählte Währung, die nicht
     * Euro ist, gesendet, wenn der Server noch seinen Standard hat; in jedem anderen Fall gewinnt der Server. Ein Code,
     * den diese Version nicht kennt, bleibt auf beiden Seiten unberührt.
     */
    private suspend fun syncAreaCurrencies(remote: List<String>) {
        state.areaCurrencyRetry?.let { if (now().toEpochMilli() < it) return }
        val theirs = backend.areaCurrencies()
        if (theirs == null) {
            state.areaCurrencyRetry = now().toEpochMilli() + AREA_CURRENCY_PAUSE
            saveState(state)
            return
        }
        state.areaCurrencyRetry = null

        val known = state.areaCurrencies ?: mutableMapOf()
        for (area in store.all(Table.HOUSEHOLDS)) {
            val key = area.id()
            val synced = state.households[key]
            if (key !in remote || synced == null || synced.detached || synced.pullFirst) continue
            val server = theirs[key]?.takeIf { it in Currencies.known } ?: continue
            val local = area.str(CURRENCY_COLUMN)?.takeIf { it.isNotEmpty() } ?: Currencies.DEFAULT
            val last = known[key]

            /** Der Wert des Servers gilt. */
            fun take() {
                if (local != server) store.put(Table.HOUSEHOLDS, area + (CURRENCY_COLUMN to F.s(server)))
                known[key] = server
            }
            suspend fun send() {
                when (backend.saveAreaCurrency(local, key)) {
                    AreaCurrencyWrite.SAVED -> known[key] = local
                    AreaCurrencyWrite.NOT_OWNER -> take()
                    AreaCurrencyWrite.UNAVAILABLE -> Unit
                }
            }

            when {
                last != null && local != last -> send()
                last != null -> if (server != last) take()
                local == server -> known[key] = server
                local == Currencies.DEFAULT || server != Currencies.DEFAULT -> take()
                else -> send()
            }
        }
        state.areaCurrencies = known
        saveState(state)
    }

    // MARK: - Limits früherer Monate

    /**
     * Den Verlauf des Servers nimmt erst [syncLimitHistories]. Hier bleibt der des Geräts; wurde das Limit anderswo
     * geändert, behalten die Monate davor das alte.
     */
    private fun historyAfterPull(local: Row?, server: Row): String {
        if (local == null) return ""
        val changed = minOf(F.instant(server.str("updated_at")) ?: now(), now())
        return BudgetLimits.changing(
            local.str(BudgetLimits.COLUMN).orEmpty(), local.dec("spending_limit") ?: BigDecimal.ZERO,
            server.dec("spending_limit") ?: BigDecimal.ZERO, monthNumber(changed),
        )
    }

    private fun monthNumber(instant: Instant): Int = BudgetPauses.number(YearMonth.from(instant.atZone(ZoneId.systemDefault())))

    /**
     * Wie `syncLimitHistories` in iOS. Der Verlauf reist nicht mit den anderen Spalten eines Budgets: Ein Server ohne
     * die Spalte darf deren Upload nicht stören, und er wird zusammengeführt, nicht vom letzten Schreiber ersetzt. Es
     * wird nichts darüber gemerkt: Was das Gerät weiß und der Server nicht, fällt bei jedem Abgleich wieder auf und
     * kommt so auch an, wenn die Spalte erst später dazukommt.
     */
    /**
     * Schickt den Verlauf der Budgets, deren neues Limit gleich hochgeht, vor dem Limit (#538). Der Trigger des
     * Servers zählt den Monat in seiner Zeitzone: Östlich davon gälte eine Änderung am Ersten sonst schon für den
     * eben beendeten Monat. Nennt der Verlauf das neue Limit schon, hat der Trigger nichts zu ergänzen.
     */
    private suspend fun sendHistoriesOfNewLimits(budgets: Collection<Row>) {
        val changed = budgets.filter { !it.str(BudgetLimits.COLUMN).isNullOrEmpty() }
        if (changed.isEmpty()) return
        state.limitHistoryRetry?.let { if (now().toEpochMilli() < it) return }
        val theirs = backend.limitHistories()?.associateBy { it.id() } ?: return
        for (budget in changed) {
            val limit = (budget.dec("spending_limit") ?: BigDecimal.ZERO).setScale(2, RoundingMode.HALF_UP)
            val row = theirs[budget.id()] ?: continue
            if (row.dec("spending_limit")?.compareTo(limit) == 0) continue
            val server = row.str(BudgetLimits.COLUMN).orEmpty()
            val local = budget.str(BudgetLimits.COLUMN).orEmpty()
            var history = BudgetLimits.merged(server, local)
            val last = BudgetLimits.entries(history).lastOrNull()
            if (last != null && last.limit.compareTo(limit) != 0) {
                // Ab dem Monat, in dem dieses Gerät die Änderung vermerkt hat, auch wenn sie erst später hochgeht.
                val noted = BudgetLimits.entries(local).lastOrNull()
                val month = if (noted != null && noted.limit.compareTo(limit) == 0) noted.from else monthNumber(now())
                history = BudgetLimits.recording(limit, last.limit, month, history)
            }
            if (server != history) backend.saveLimitHistory(history, budget.id())
        }
    }

    /**
     * Eine Sicherung von vor der Anmeldung bringt ihr eigenes „Persönlich“ mit und nimmt das des Kontos vom Gerät.
     * Beide werden wieder eins (#539). Läuft bei jedem Abgleich, also auch nach einem Import ohne Verbindung.
     */
    private suspend fun adoptAccountPersonalAfterImport(remote: List<String>) {
        if (state.households.isEmpty()) return
        val areas = store.all(Table.HOUSEHOLDS).map(Household::of)
        val local = areas.map { it.id }.toSet()
        // Vom Gerät genommen und noch nicht neu geholt.
        val removed = remote.filter { it !in local && state.households[it]?.pullFirst == true }
        // Nur für einen Bereich, den das Konto nie gesehen hat.
        val unknown = Household.personalAreas(areas).filter { !it.isArchived && state.households[it.id] == null }
        if (removed.isEmpty() || unknown.size != 1) return
        val target = mergeLocalPersonalIntoAccount(store, backend, files, removed) ?: return
        state.households.remove(target)
        state.areaPrefs?.remove(target)
        state.areaCurrencies?.remove(target)
        saveState(state)
    }

    private suspend fun syncLimitHistories(paused: Set<String>) {
        state.limitHistoryRetry?.let { if (now().toEpochMilli() < it) return }
        val rows = backend.limitHistories()
        if (rows == null) {
            state.limitHistoryRetry = now().toEpochMilli() + LIMIT_HISTORY_PAUSE
            saveState(state)
            return
        }
        if (state.limitHistoryRetry != null) {
            state.limitHistoryRetry = null
            saveState(state)
        }
        val theirs = rows.associateBy { it.id() }

        val outgoing = mutableListOf<Pair<String, String>>()
        store.transaction {
            for (budget in store.all(Table.BUDGETS)) {
                val household = budget.str("household_id") ?: continue
                val synced = state.households[household]
                if (household in paused || synced == null || synced.detached || synced.pullFirst) continue
                // Nur solange beide Seiten dasselbe Limit haben. Eine Änderung, die noch unterwegs ist, kommt erst
                // an, sonst berichtigten sich zwei Geräte ohne Ende.
                val row = theirs[budget.id()] ?: continue
                val limit = row.dec("spending_limit") ?: continue
                val mine = (budget.dec("spending_limit") ?: BigDecimal.ZERO).setScale(2, RoundingMode.HALF_UP)
                if (limit.compareTo(mine) != 0) continue
                val server = row.str(BudgetLimits.COLUMN).orEmpty()
                val local = budget.str(BudgetLimits.COLUMN).orEmpty()
                var history = BudgetLimits.merged(server, local)
                BudgetLimits.entries(history).lastOrNull()?.let { last ->
                    history = BudgetLimits.changing(history, last.limit, limit, monthNumber(now()))
                }
                if (local != history) store.put(Table.BUDGETS, budget + (BudgetLimits.COLUMN to F.s(history)))
                if (server != history) outgoing += budget.id() to history
            }
        }
        for ((budget, history) in outgoing) backend.saveLimitHistory(history, budget)
    }

    // MARK: - Einstellungen

    private suspend fun syncSettings() {
        for (table in AccountTable.entries) {
            val row = backend.accountRow(table)
            val local = settings.read(table)
            val remote = row?.let { r -> table.columns.associateWith { r.str(it) ?: "" } }
            var last = state.account[table.raw]
            // Eine Spalte, die nach dem letzten Abgleich dazukam: Eine Wahl hier wird gesendet,
            // ein Standardwert hier übernimmt, was das Konto hat.
            if (last != null && local != null) {
                val untouched = settings.untouched(table)
                val known = last.toMutableMap()
                for (column in table.columns) {
                    if (column in known) continue
                    val mine = local[column]
                    known[column] = if (mine == untouched[column]) mine ?: "" else remote?.get(column) ?: ""
                }
                last = known
            }
            val isDefault = local == null || settings.isDefault(table, local)

            var upload = false
            var take = false
            if (last != null && local != null && local != last) {
                upload = true
            } else if (remote != null && remote != last) {
                // Beim ersten Kontakt übernimmt ein Konto ohne Namen diesen.
                if (last == null && table == AccountTable.PROFILES &&
                    remote["display_name"] == "" && !isDefault && local != null
                ) {
                    upload = true
                } else {
                    take = true
                }
            } else if (remote == null && local != null && !isDefault) {
                // Voreinstellungen sagen nichts und ersetzen keine Wahl eines anderen Geräts.
                upload = true
            }

            if (upload && local != null) {
                backend.saveAccountRow(local, table)
                state.account[table.raw] = local
            } else if (take && remote != null) {
                if (local != remote) settings.write(table, remote)
                state.account[table.raw] = remote
            } else {
                continue
            }
            saveState(state)
        }
    }

    companion object {
        private val json = Json

        /**
         * Holt die Belege der Buchungen, die auf dem Gerät fehlen (alle Bereiche, wenn [household]
         * null ist). Eine Datei, die der Server nicht mehr hat, wird übergangen. Bricht eine Anfrage
         * ab (keine Verbindung), hört das Holen auf. Gibt die Zahl der Belege zurück, die nicht
         * geholt werden konnten, weil der Server nicht antwortete.
         */
        suspend fun fetchMissingReceipts(
            store: RowStore, backend: SyncBackend, files: ReceiptFiles, household: String? = null,
        ): Int {
            val wanted = store.all(Table.TRANSACTIONS, household).filter { !it.isDeleted() }.mapNotNull { row ->
                row.str(ReceiptPath.COLUMN)?.takeIf { ReceiptPath.belongs(it, row.str("household_id").orEmpty(), row.id()) && files.read(it) == null }
            }
            for ((index, path) in wanted.withIndex()) {
                try {
                    backend.downloadReceipt(path)?.let { files.write(path, it) }
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    return wanted.size - index
                }
            }
            return 0
        }

        /** Zeilen je Anfrage beim Hochladen und beim Löschen (die IDs stehen in der Anfrage). */
        const val UPLOAD_PORTION = 500
        const val DELETION_PORTION = 100

        /** Fehlt die Tabelle auf dem Server, so lange keine neue Anfrage (eine Stunde). */
        const val AREA_PREFS_PAUSE = 3_600_000L

        /** Fehlt die Spalte der Währung auf dem Server, so lange keine neue Anfrage (eine Stunde). */
        const val AREA_CURRENCY_PAUSE = 3_600_000L

        /** Ebenso für die Spalte der Limits früherer Monate. */
        const val LIMIT_HISTORY_PAUSE = 3_600_000L

        fun holdsDeletions(count: Int, synced: Int, allowed: Int?): Boolean {
            if (!(count > 20 && count * 2 > synced)) return false
            return allowed == null || count > allowed
        }

        /** Die Person bestätigt die angehaltenen Löschungen; der nächste Abgleich schickt sie. */
        fun allowDeletions(state: SyncState, household: String, count: Int) {
            state.households[household]?.allowedDeletions = count
        }

        /**
         * Die Löschungen waren nicht gewollt: Was hier fehlt, kommt mit dem nächsten
         * Abgleich aus dem Konto zurück. Änderungen an den übrigen Einträgen bleiben.
         */
        fun restoreMissing(store: RowStore, state: SyncState, household: String) {
            val known = state.households[household] ?: return
            for (key in known.fingerprints.keys.toList()) {
                val parts = key.split("/")
                if (parts.size != 2) continue
                val table = Table.from(parts[0]) ?: continue
                val present = if (table == Table.HOUSEHOLDS) store.get(table, parts[1]) != null
                else store.all(table, household).any { it.id() == parts[1] }
                // Ohne Fingerabdruck ist die Zeile für dieses Gerät wieder neu.
                if (!present) {
                    known.fingerprints.remove(key)
                    known.changedAt.remove(key)
                }
            }
            // Von vorn, damit auch lange abgeglichene Zeilen wieder geladen werden.
            known.cursor = 0
            known.allowedDeletions = null
            // Gewollt ist der Stand des Kontos: Ein früherer Import holt nichts mehr zurück.
            known.imported = null
            known.importedAt = null
        }

        const val ARCHIVE_DATE = "archived_at"
        const val PAUSED_PERIODS = "paused_periods"
        const val IS_HIDDEN = "is_hidden"

        /** Wie ein Budget endete; auf dem Server `not null`, hier leer, solange es nicht geholt ist. */
        val BUDGET_END_COLUMNS = setOf(PAUSED_PERIODS, IS_HIDDEN)

        /** Gehört nicht zu den Spalten eines Bereichs: siehe `syncAreaCurrencies`. */
        const val CURRENCY_COLUMN = "currency"

        /** Spalten einer Bereichszeile, die jede Person für sich wählt. */
        val PERSONAL_AREA_COLUMNS = setOf("sort_order", "is_archived")

        private fun isHouseholdRow(row: Row) = row.containsKey("green_budget_threshold")

        /** Fingerabdruck eines Standes; Schlüssel sortiert, damit er stabil ist. */
        fun fingerprint(row: Row): String {
            // Reihenfolge und Archiv eines Bereichs sind die Wahl der Person (user_area_prefs), nicht des Bereichs:
            // Sie gehören nicht zum Stand der Bereichszeile und lösen keinen Upload aus.
            // Die Währung hat ihren eigenen Abgleich und gehört auch nicht zum Stand der Zeile.
            // Ebenso der Verlauf der Limits eines Budgets.
            val sorted = JsonObject((if (isHouseholdRow(row)) row - PERSONAL_AREA_COLUMNS - CURRENCY_COLUMN else row - BudgetLimits.COLUMN).toSortedMap())
            val text = json.encodeToString(JsonObject.serializer(), sorted)
            return MessageDigest.getInstance("SHA-256").digest(text.toByteArray())
                .joinToString("") { "%02x".format(it) }
        }

        /**
         * Gewinnt der Server? Ja, wenn jemand die Zeile dort nach dieser lokalen
         * Änderung geändert hat; ein Upload würde die neuere Zeile durch eine ältere
         * ersetzen. Ohne bekannte frühere Fassung oder Datum wird nichts zurückgehalten.
         */
        fun serverWins(base: String?, server: String?, changedAt: Instant?): Boolean {
            if (base == null || server == null || base == server || changedAt == null) return false
            val serverDate = F.instant(server) ?: return false
            // Derselbe Zeitpunkt in anderer Schreibweise ist keine Änderung.
            if (F.instant(base) == serverDate) return false
            return serverDate.isAfter(changedAt)
        }

        /** Ob die Zeile auf dem Server noch die Fassung ist, die dieses Gerät zuletzt gesehen hat. */
        private fun isUnchanged(row: Row, version: String?): Boolean {
            val current = row.str("updated_at")
            if (version == null || current == null) return false
            return version == current || F.instant(version)?.let { it == F.instant(current) } == true
        }

        fun now(): JsonElement = F.timestamp(Instant.now())
    }
}
