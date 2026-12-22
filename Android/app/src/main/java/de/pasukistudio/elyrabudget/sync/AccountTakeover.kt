package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.RowStore
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str

/**
 * „Daten übernehmen“ beim Kontowechsel: Die Daten auf dem Gerät gehen als Kopie
 * ins neue Konto. Bereiche, die das bisherige Konto abgeglichen hat, liegen mit
 * ihren IDs auf dessen Server; unter denselben IDs käme im neuen Konto nichts an
 * (der Server nennt sie „schon von jemand anderem angelegt“). Sie bekommen deshalb
 * neue IDs. Die neuen IDs folgen aus den alten und dem Konto, also gibt ein
 * unterbrochener und wiederholter Durchgang dasselbe Ergebnis.
 *
 * Kommt das Gerät zu einem Konto zurück, das das Original schon hat, nimmt die Kopie
 * dessen IDs wieder an ([originals]); sonst läge danach alles doppelt darin.
 *
 * Das alte Konto bleibt, wie es ist: Es wird nichts hochgeladen, geändert oder gelöscht.
 */
object AccountTakeover {
    /** Wohin die Belegdateien beim Umbenennen gehen. */
    interface ReceiptWriter : ReceiptFiles {
        override fun write(path: String, data: ByteArray)
    }

    /**
     * Welche Bereiche ihre IDs wechseln und welche bleiben.
     *
     * - `renew`: das bisherige Konto hat den Bereich abgeglichen, das neue kennt ihn nicht.
     * - `alreadyInAccount`: der Bereich gehört dem neuen Konto schon (etwa als Mitglied),
     *   er wird nicht kopiert und gleicht ganz normal ab.
     * - Alles andere (nie abgeglichen) behält seine ID und kommt als neuer Bereich ins Konto.
     */
    data class Plan(val renew: Set<String>, val alreadyInAccount: Set<String>)

    fun plan(local: Collection<String>, oldAccountAreas: Set<String>, accountAreas: Set<String>): Plan {
        val mine = local.map { it.lowercase() }.toSet()
        val old = oldAccountAreas.map { it.lowercase() }.toSet()
        val account = accountAreas.map { it.lowercase() }.toSet()
        return Plan(
            renew = mine.filter { it in old && it !in account }.toSet(),
            alreadyInAccount = mine.filter { it in account }.toSet(),
        )
    }

    /** Was die Übernahme getan hat, für die Anzeige. */
    data class Result(
        val areasCopied: Int = 0,
        val areasKept: Int = 0,
        val areasSkipped: Int = 0,
        val budgets: Int = 0,
        val fixedCosts: Int = 0,
        val savingsGoals: Int = 0,
        val transactions: Int = 0,
        val contributions: Int = 0,
        val allocations: Int = 0,
        val receiptsCopied: Int = 0,
        /** Belege, deren Datei auf dem Gerät fehlte; die Buchung kommt ohne. */
        val receiptsMissing: Int = 0,
        /** Alter zu neuer Bereichs-ID, damit die Oberfläche die Auswahl nachziehen kann. */
        val renamed: Map<String, String> = emptyMap(),
    ) {
        val rows: Int get() = budgets + fixedCosts + savingsGoals + transactions + contributions + allocations
    }

    /** Spalten, die auf die ID einer anderen Zeile zeigen. */
    private val references = listOf(
        "household_id", "budget_id", "fixed_cost_id", "savings_goal_id", "savings_contribution_id",
        "round_up_contribution_id", "round_up_reserve_id", "transaction_id",
    )

    /**
     * Der Abgleichstand eines Kontos, in dem Bereiche, die nicht mehr auf dem Gerät liegen, zuerst neu
     * aus dem Konto kommen (iOS `forgetting`). Sonst hielte der Abgleich ihr Fehlen für eine bewusste
     * Löschung. Der Rest bleibt, so gehen ungesendete Änderungen an Bereichen, die schon im Konto
     * liegen, beim Übernehmen nicht verloren.
     */
    fun forgetting(state: SyncState, missingFrom: Set<String>): SyncState = state.copy(
        households = state.households
            .mapValues { (id, known) -> if (id in missingFrom) known else known.copy(pullFirst = true) }
            .toMutableMap(),
    )

    /**
     * „Daten übernehmen“ als Ganzes: Kopie, „Persönlich“ zusammenführen und der Stand, mit dem das neue
     * Konto weiter abgleicht.
     *
     * - Jeder Bereich auf dem Gerät steht danach im Stand des neuen Kontos, auch vor dem ersten Abgleich.
     *   Wechselt die Person vorher wieder, gilt er so als dessen Bereich.
     * - Kommt ein geteilter Bereich oder einer über ein fremdes „Persönlich“ zurück, gilt zuerst der Stand
     *   des Kontos: Änderungen und Löschungen aus der Kopie wirken dort nicht. Neu Angelegtes kommt hinzu.
     * - Bei Bereichen, in denen beide Konten sind, gilt ebenfalls zuerst der Server; was das bisherige Konto
     *   noch nicht gesendet hatte, geht mit.
     * - In beiden Fällen merkt sich der Stand, wie die Zeilen gerade aussehen (`switched`): Was die Person
     *   danach ändert oder löscht, geht nicht verloren, auch wenn der erste Abgleich erst später gelingt.
     *
     * [save] hält unterwegs fest, was zuerst aus dem Konto kommen muss: Endet die App mitten in der
     * Übernahme, ließe sich das danach nicht mehr erkennen.
     */
    suspend fun takeOver(
        repo: Repository,
        backend: SyncBackend,
        files: ReceiptWriter,
        user: String,
        old: SyncState,
        target: SyncState,
        accounts: Collection<String>,
        save: (SyncState) -> Unit = {},
    ): Pair<Result, SyncState> {
        val store = repo.store
        fun local() = store.all(Table.HOUSEHOLDS).map { it.id() }.toSet()
        val localBefore = local()
        val accountAreas = backend.householdIds().toSet()
        val shared = backend.sharedHouseholds()
        // Was in einem geteilten Bereich liegt, bekommt seine ID nur dort zurück: Aus der Kopie
        // heraus verschoben, verschwände es sonst bei den anderen.
        val anchored = target.households.filterKeys { it in shared }
            .flatMap { (area, known) -> known.fingerprints.keys.map { it.substringAfter('/') to area } }
            .toMap()
        val plan = plan(localBefore, old.households.keys, accountAreas)
        val originals = originals(target, accounts, accountAreas)
        val returning = plan.renew.mapNotNull { originals[it] }.toSet()
        val state = forgetting(target, localBefore + (returning - shared))
        // Auch ein Import vor dem Wechsel zählt nicht mehr: Gelöschtes holt die Kopie nicht zurück.
        state.households.values.forEach { it.switched = null; it.switchedReceipts = null; it.imported = null; it.importedAt = null }
        if (state.households.values.any { it.pullFirst }) save(state)

        val outcome = copy(store, files, user, plan, originals, anchored)
        // Ein „Persönlich“ des Kontos und die Kopie hier werden eins, auch bei Rückkehr zu einem Konto
        // mit altem Stand (sonst läge „Persönlich“ danach doppelt im Konto).
        runCatching { mergeLocalPersonalIntoAccount(repo, backend, files) }

        for (area in local()) {
            val known = state.households[area]
            val previous = old.households[area]?.takeIf { area in plan.alreadyInAccount && !it.detached }
            state.households[area] = when {
                previous != null -> (known ?: SyncState.HouseholdState()).copy(
                    pullFirst = true,
                    // War auch der alte Stand noch nicht abgeglichen, gilt dessen Merkzettel weiter.
                    switched = if (previous.pullFirst) previous.switched else previous.fingerprints.toMutableMap(),
                    switchedReceipts = if (previous.pullFirst) previous.switchedReceipts else previous.receipts.toMutableMap(),
                    versions = previous.versions.toMutableMap(),
                )
                known == null -> SyncState.HouseholdState(pullFirst = true)
                known.pullFirst -> noteSwitched(store, area, known)
                else -> known
            }
        }
        return outcome to state
    }

    /** Wie die Zeilen des Kontos direkt nach dem Wechsel auf dem Gerät aussehen. */
    private fun noteSwitched(store: RowStore, area: String, known: SyncState.HouseholdState): SyncState.HouseholdState {
        val rows = mutableMapOf<String, String>()
        val receipts = mutableMapOf<String, String>()
        for (table in Table.entries) {
            val current = if (table == Table.HOUSEHOLDS) listOfNotNull(store.get(table, area)) else store.all(table, area)
            for (row in current) {
                val key = "${table.raw}/${row.id()}"
                if (key !in known.fingerprints) continue
                rows[key] = SyncEngine.fingerprint(row)
                val path = row.str(ReceiptPath.COLUMN)
                if (table == Table.TRANSACTIONS && path != null && known.receipts[row.id()] == path) receipts[row.id()] = path
            }
        }
        return known.copy(switched = rows, switchedReceipts = receipts)
    }

    /** Neue ID, aus der alten und dem Konto. */
    fun fresh(user: String, id: String): String =
        DeterministicId.uuid("account-copy|${user.lowercase()}|${id.lowercase()}").toString().lowercase()

    /**
     * Kopie-ID zu der ID, unter der das Zielkonto den Eintrag schon hat. Die Kopien folgen
     * aus Konto und alter ID ([fresh]), also lässt sich das ausrechnen und braucht keine
     * eigene Liste; es gilt auch für Kopien, die vor diesem Stand entstanden sind.
     *
     * [target] ist der Abgleichstand des Zielkontos, [accounts] sind die Konten, mit denen das
     * Gerät abgeglichen hat. Bereiche, die das Konto nicht mehr hat ([accountAreas]), zählen nicht.
     * `depth` deckt auch den Weg über mehrere Konten ab (A, B, C, zurück zu A).
     */
    fun originals(target: SyncState, accounts: Collection<String>, accountAreas: Set<String>, depth: Int = 3): Map<String, String> {
        val areas = accountAreas.map { it.lowercase() }.toSet()
        var copies: Map<String, String> = target.households.filterKeys { it.lowercase() in areas }.values
            .flatMap { it.fingerprints.keys }
            .map { it.substringAfter('/') }
            .associateWith { it }
        val result = mutableMapOf<String, String>()
        val users = accounts.map { it.lowercase() }.toSet()
        repeat(depth) {
            copies = buildMap { for ((id, original) in copies) for (user in users) put(fresh(user, id), original) }
            copies.forEach { (copy, original) -> result.putIfAbsent(copy, original) }
        }
        return result
    }

    /**
     * Kopiert die Bereiche in `plan.renew` unter neuen IDs, samt Belegdateien. Erst werden
     * die Dateien abgelegt, dann die Zeilen in einem Schritt getauscht: Scheitert eine
     * Datei, ist an den Zeilen nichts geändert.
     */
    fun copy(
        store: RowStore,
        files: ReceiptWriter,
        user: String,
        plan: Plan,
        originals: Map<String, String> = emptyMap(),
        anchored: Map<String, String> = emptyMap(),
    ): Result {
        val groups = store.all(Table.HOUSEHOLDS).filter { it.id() in plan.renew }
        val skipped = plan.alreadyInAccount.size
        val local = store.all(Table.HOUSEHOLDS).map { it.id() }.toSet()
        val kept = (local - plan.renew - plan.alreadyInAccount).size
        if (groups.isEmpty()) return Result(areasKept = kept, areasSkipped = skipped)

        val rows = mutableMapOf<Table, List<Row>>()
        rows[Table.HOUSEHOLDS] = groups
        for (table in Table.entries.filter { it != Table.HOUSEHOLDS }) {
            rows[table] = groups.flatMap { store.all(table, it.id()) }
        }

        val map = mutableMapOf<String, String>()
        // Eine ID, die hier schon liegt, wird nicht ein zweites Mal vergeben.
        val taken = Table.entries.flatMap { table -> store.all(table).map { it.id() } }.toMutableSet()
        for (table in Table.entries) for (row in rows.getValue(table)) {
            val household = row.str("household_id")?.let { map[it.lowercase()] }
            val original = originals[row.id()]?.takeIf { table == Table.HOUSEHOLDS || anchored[it] == null || anchored[it] == household }
            map[row.id()] = original?.takeIf(taken::add) ?: fresh(user, row.id())
        }

        // Feste IDs der Automatik zuerst: Sie gewinnen gegen die einfache Kopie.
        for (item in rows.getValue(Table.TRANSACTIONS)) {
            fun derive(oldId: String?, prefix: String, newMarker: String) {
                if (oldId != null) map[oldId.lowercase()] = DeterministicId.uuid("$prefix|$newMarker").toString().lowercase()
            }
            val cost = item.str("fixed_cost_id")?.lowercase()
            val costDay = F.date(item.str("fixed_cost_occurrence_date"))
            val newCost = cost?.let(map::get)
            if (cost != null && newCost != null && costDay != null) {
                val old = DeterministicId.marker(cost, costDay)
                val new = DeterministicId.marker(newCost, costDay)
                if (item.id() == DeterministicId.uuid("fixedcost-booking|$old").toString().lowercase()) {
                    derive(item.id(), "fixedcost-booking", new)
                }
                val redemption = item.str("savings_contribution_id")?.lowercase()
                if (redemption != null && redemption == DeterministicId.uuid("fixedcost-redemption|$old").toString().lowercase()) {
                    derive(redemption, "fixedcost-redemption", new)
                }
            }
            val goal = item.str("savings_goal_id")?.lowercase()
            val goalDay = F.date(item.str("savings_goal_occurrence_date"))
            val newGoal = goal?.let(map::get)
            if (goal != null && newGoal != null && goalDay != null) {
                val old = DeterministicId.marker(goal, goalDay)
                val new = DeterministicId.marker(newGoal, goalDay)
                if (item.id() == DeterministicId.uuid("savings-booking|$old").toString().lowercase()) {
                    derive(item.id(), "savings-booking", new)
                }
                val contribution = item.str("savings_contribution_id")?.lowercase()
                if (contribution != null && contribution == DeterministicId.uuid("savings-contribution|$old").toString().lowercase()) {
                    derive(contribution, "savings-contribution", new)
                }
            }
        }
        // Das Monatsbudget hat eine feste ID aus Bereich und Monat.
        for (item in rows.getValue(Table.ALLOCATIONS)) {
            val household = item.str("household_id")?.lowercase() ?: continue
            val month = F.date(item.str("month")) ?: continue
            if (item.id() == DeterministicId.allocation(household, month)) {
                map[item.id()] = DeterministicId.allocation(map.getValue(household), month)
            }
        }

        // Belege: neue Pfade nach den neuen IDs; die Dateien werden zuerst abgelegt.
        val receiptPaths = mutableMapOf<String, String?>()
        var receiptsCopied = 0
        var receiptsMissing = 0
        for (item in rows.getValue(Table.TRANSACTIONS)) {
            val path = item.str(ReceiptPath.COLUMN) ?: continue
            val household = item.str("household_id").orEmpty()
            val name = ReceiptPath.filename(path)
            val data = if (name != null && ReceiptPath.belongs(path, household, item.id())) files.read(path) else null
            if (name == null || data == null) {
                receiptPaths[item.id()] = null
                receiptsMissing++
                continue
            }
            val target = ReceiptPath.make(map.getValue(household.lowercase()), map.getValue(item.id()), name)
            files.write(target, data)
            receiptPaths[item.id()] = target
            receiptsCopied++
        }

        fun renewed(table: Table, row: Row): Row {
            val out = row.toMutableMap()
            out["id"] = F.s(map.getValue(row.id()))
            for (column in references) {
                val value = row.str(column) ?: continue
                map[value.lowercase()]?.let { out[column] = F.s(it) }
            }
            if (table == Table.TRANSACTIONS && receiptPaths.containsKey(row.id())) {
                out[ReceiptPath.COLUMN] = F.s(receiptPaths[row.id()])
            }
            return out
        }

        store.transaction {
            // Erst alles Neue schreiben, dann das Alte entfernen: Bricht es ab, wiederholt sich derselbe Durchgang.
            for (table in Table.entries) for (row in rows.getValue(table)) store.put(table, renewed(table, row))
            for (table in Table.entries.reversed()) for (row in rows.getValue(table)) store.delete(table, row.id())
        }

        return Result(
            areasCopied = groups.size,
            areasKept = kept,
            areasSkipped = skipped,
            budgets = rows.getValue(Table.BUDGETS).size,
            fixedCosts = rows.getValue(Table.FIXED_COSTS).size + rows.getValue(Table.INSTALLMENT_PLANS).size,
            savingsGoals = rows.getValue(Table.SAVINGS_GOALS).size,
            transactions = rows.getValue(Table.TRANSACTIONS).size,
            contributions = rows.getValue(Table.CONTRIBUTIONS).size,
            allocations = rows.getValue(Table.ALLOCATIONS).size,
            receiptsCopied = receiptsCopied,
            receiptsMissing = receiptsMissing,
            renamed = groups.associate { it.id() to map.getValue(it.id()) },
        )
    }
}
