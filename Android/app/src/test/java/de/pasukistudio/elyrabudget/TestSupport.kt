package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.RowStore
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.AccountTable
import de.pasukistudio.elyrabudget.sync.AreaCurrencyWrite
import de.pasukistudio.elyrabudget.sync.ReceiptFiles
import de.pasukistudio.elyrabudget.sync.ReceiptRefused
import de.pasukistudio.elyrabudget.sync.SyncBackend
import de.pasukistudio.elyrabudget.sync.SyncEngine
import de.pasukistudio.elyrabudget.sync.SyncState
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive

class MemoryStore : RowStore {
    private val rows = mutableMapOf<Pair<Table, String>, Row>()
    override fun all(table: Table, household: String?) =
        rows.filterKeys { it.first == table }.values.filter { household == null || it.str(table.householdColumn) == household }
    override fun get(table: Table, id: String) = rows[table to id]
    override fun put(table: Table, row: Row) { rows[table to row.id()] = row }
    override fun delete(table: Table, id: String) { rows.remove(table to id) }
    override fun <T> transaction(block: () -> T): T = block()
    fun clearAll() = rows.clear()
}

/** Ein Server im Speicher mit Änderungszähler je Haushalt, wie `sync.sql`. */
class FakeServer {
    val tables = Table.entries.associateWith { mutableMapOf<String, MutableMap<String, kotlinx.serialization.json.JsonElement>>() }
    val counters = mutableMapOf<String, Long>()
    val members = mutableMapOf<String, MutableSet<String>>() // Haushalt -> Konten
    val account = mutableMapOf<String, MutableMap<String, String>>()
    val storage = mutableMapOf<String, ByteArray>()
    /** `user_area_prefs`: Konto zu Bereich zu Zeile; ohne Tabelle (false) wie ein Server ohne die Migration. */
    val areaPrefs = mutableMapOf<String, MutableMap<String, Row>>()
    var hasAreaPrefsTable = true
    /** Falsch: eine Datenbank ohne die Spalte `households.currency`. */
    var supportsAreaCurrency = true
    /** Bereich zu dem Konto, das ihn besitzt; bei unbekanntem Besitzer darf jeder schreiben. */
    val owners = mutableMapOf<String, String>()
    var areaCurrencyRequests = 0
    var areaCurrencyWrites = 0
    /** Einladungscode (bereinigt) zu Name und Währung des Bereichs, für `invitation_preview`. */
    val invitations = mutableMapOf<String, Pair<String, String>>()
    /** Falsch: ein Server ohne die Funktion `invitation_preview`. */
    var hasInvitationPreview = true

    /** Die Antwort der Funktion `invitation_preview` wie PostgREST: eine Liste mit einer Zeile, bei falschem Code leer. */
    fun invitationPreview(code: String): String {
        if (!hasInvitationPreview) throw IllegalStateException("Could not find the function public.invitation_preview(code)")
        val found = invitations[code] ?: return "[]"
        return """[{"name":"${found.first}","currency":"${found.second}"}]"""
    }
    /** Falsch: ein Server ohne `budgets.paused_periods` und `is_hidden`. */
    var supportsBudgetEnds = true
    var storageFull = false
    /** Falsch: eine Datenbank ohne die Spalte `budgets.limit_history`. */
    var supportsLimitHistory = true
    var limitHistoryRequests = 0
    var limitHistoryWrites = 0
    /** Der Monat der Uhr des Servers für die Limits, die er selbst vermerkt. */
    var limitMonth = de.pasukistudio.elyrabudget.data.BudgetPauses.number(java.time.YearMonth.now())
    /** Bereiche, die für jedes Konto pausieren. */
    val pausedHouseholds = mutableSetOf<String>()
    /** Die Uhr des Servers; `updated_at` jeder geschriebenen Zeile. */
    var clock: java.time.Instant = java.time.Instant.parse("2026-12-01T08:00:00Z")

    fun stamp(table: Table, row: Row, household: String): MutableMap<String, kotlinx.serialization.json.JsonElement> {
        val seq = (counters[household] ?: 0) + 1
        counters[household] = seq
        val merged = tables.getValue(table)[row.id()] ?: mutableMapOf()
        // Gelöschtes bleibt gelöscht, außer die App sagt es mit deleted_at = null.
        val wasDeleted = merged["deleted_at"].let { it != null && it !is JsonNull }
        val wasArchived = merged["is_archived"] == JsonPrimitive(true)
        val isNew = merged.isEmpty()
        val dateBefore = merged["archived_at"]
        val limitBefore = merged.str("spending_limit")?.toBigDecimal()
        val historyBefore = merged.str("limit_history").orEmpty()
        merged.putAll(row)
        if (table == Table.BUDGETS) {
            if (!supportsLimitHistory) {
                merged.remove("limit_history")
            } else {
                if (merged["limit_history"] == null) merged["limit_history"] = JsonPrimitive("")
                // Wie der Trigger `zz_keep_budget_limit_history`.
                val limit = merged.str("spending_limit")?.toBigDecimal()
                // Ein zurückgeholtes Budget ohne Verlauf bleibt ohne: Sein Limit kann schon geleert sein.
                val revived = wasDeleted && historyBefore.isEmpty()
                if (!revived && limitBefore != null && limit != null && limitBefore.compareTo(limit) != 0 && row["limit_history"] == null) {
                    merged["limit_history"] = JsonPrimitive(
                        de.pasukistudio.elyrabudget.data.BudgetLimits.recording(limit, limitBefore, limitMonth, historyBefore),
                    )
                }
            }
        }
        if (table == Table.BUDGETS) {
            for ((column, default) in mapOf("paused_periods" to JsonPrimitive(""), "is_hidden" to JsonPrimitive(false))) {
                // Der echte Zugriff lässt sie ohne die Spalten weg (`SupabaseBackend.upsert`).
                if (!supportsBudgetEnds) { merged.remove(column); continue }
                check(row[column] !is JsonNull) { "null value in column $column violates not-null constraint" }
                if (merged[column] == null) merged[column] = default
            }
        }
        // Wie der Trigger `stamp_budget_archive` aus budget-archived-at.sql.
        if (table == Table.BUDGETS) {
            if (merged["is_archived"] != JsonPrimitive(true)) {
                merged["archived_at"] = JsonNull
            } else if (isNew && (merged["archived_at"] == null || merged["archived_at"] == JsonNull) ||
                !isNew && !wasArchived && merged["archived_at"] == dateBefore
            ) {
                merged["archived_at"] = JsonPrimitive(clock.toString())
            }
        }
        if (wasDeleted && row["deleted_at"] == null) merged["deleted_at"] = tables.getValue(table)[row.id()]!!["deleted_at"]!!
        merged["change_seq"] = JsonPrimitive(seq)
        merged["updated_at"] = JsonPrimitive(clock.toString())
        tables.getValue(table)[row.id()] = merged
        return merged
    }

    fun backend(user: String) = object : SyncBackend {
        override suspend fun householdIds() = members.filterValues { user in it }.keys.toList()
        override suspend fun sharedHouseholds() = members.filterValues { user in it && it.size > 1 }.keys.toSet()
        override suspend fun sequence(household: String): Long {
            // Wie `household_seq` in der Pause.
            if (household in pausedHouseholds) throw de.pasukistudio.elyrabudget.sync.HttpFailure(403, "42501", "sharing paused")
            return counters[household] ?: 0
        }
        override suspend fun rows(table: Table, household: String, after: Long, upTo: Long) =
            tables.getValue(table).values.filter {
                it[table.householdColumn]?.let { v -> (v as JsonPrimitive).content } == household &&
                    (it["change_seq"] as JsonPrimitive).content.toLong() in (after + 1)..upTo
            }.sortedBy { (it["change_seq"] as JsonPrimitive).content.toLong() }
        override suspend fun createHousehold(row: Row) {
            val id = row.id()
            if (tables.getValue(Table.HOUSEHOLDS).containsKey(id)) throw IllegalStateException("duplicate")
            members.getOrPut(id) { mutableSetOf() } += user
            var created = row
            // Wie die Spalte: Ihr Standard ist Euro, und ein Server ohne sie lässt sie weg (die App schickt es dann ohne).
            if (supportsAreaCurrency) {
                if (created["currency"] == null) created = created + ("currency" to JsonPrimitive("EUR"))
                owners[id] = user
            } else {
                created = created - "currency"
            }
            stamp(Table.HOUSEHOLDS, created, id)
        }
        override suspend fun upsert(rows: List<Row>, table: Table) {
            for (row in rows) stamp(table, row, row.str(table.householdColumn)!!)
        }
        override suspend fun markDeleted(ids: List<String>, table: Table) {
            for (id in ids) {
                val existing = tables.getValue(table)[id] ?: continue
                // In der Pause sieht die Regel des Servers die Zeile nicht: nichts passiert, ohne Fehler.
                if (existing.str(table.householdColumn) in pausedHouseholds) continue
                stamp(table, mapOf("id" to JsonPrimitive(id), "deleted_at" to JsonPrimitive(clock.toString())), existing.str(table.householdColumn)!!)
                    .also { }
            }
        }
        override suspend fun uploadReceipt(data: ByteArray, path: String) {
            if (storageFull) throw ReceiptRefused()
            storage[path] = data
        }
        override suspend fun downloadReceipt(path: String) = storage[path]
        override suspend fun deleteReceipts(paths: List<String>) { paths.forEach { storage.remove(it) } }
        override suspend fun versions(ids: List<String>, table: Table) =
            ids.mapNotNull { id -> tables.getValue(table)[id]?.get("updated_at")?.let { id to (it as JsonPrimitive).content } }.toMap()
        override suspend fun areaPrefs(): List<Row>? =
            if (!hasAreaPrefsTable) null else areaPrefs[user]?.values?.toList().orEmpty()
        override suspend fun saveAreaPrefs(rows: List<Row>): Boolean {
            if (!hasAreaPrefsTable) return false
            for (row in rows) areaPrefs.getOrPut(user) { mutableMapOf() }[row.str("household_id")!!] = row
            return true
        }
        override suspend fun areaCurrencies(): Map<String, String>? {
            areaCurrencyRequests++
            if (!supportsAreaCurrency) return null
            return tables.getValue(Table.HOUSEHOLDS).filterKeys { user in members[it].orEmpty() }
                .mapValues { (it.value["currency"] as? JsonPrimitive)?.takeIf { p -> p !is JsonNull }?.content ?: "EUR" }
        }
        override suspend fun saveAreaCurrency(code: String, household: String): AreaCurrencyWrite {
            if (!supportsAreaCurrency) return AreaCurrencyWrite.UNAVAILABLE
            val owner = owners[household]
            if (owner != null && owner != user) return AreaCurrencyWrite.NOT_OWNER
            tables.getValue(Table.HOUSEHOLDS)[household]?.set("currency", JsonPrimitive(code))
            areaCurrencyWrites++
            return AreaCurrencyWrite.SAVED
        }
        override suspend fun limitHistories(): List<Row>? {
            limitHistoryRequests++
            if (!supportsLimitHistory) return null
            return tables.getValue(Table.BUDGETS).values.filter {
                val household = it.str("household_id").orEmpty()
                user in members[household].orEmpty() && household !in pausedHouseholds
            }.map { row ->
                row.filterKeys { it == "id" || it == "spending_limit" } + ("limit_history" to (row["limit_history"] ?: JsonPrimitive("")))
            }
        }

        /** Wie der Trigger: `updated_at` bleibt, der Zähler geht weiter. */
        override suspend fun saveLimitHistory(history: String, budget: String) {
            val row = tables.getValue(Table.BUDGETS)[budget] ?: return
            val household = row.str("household_id") ?: return
            if (!supportsLimitHistory || user !in members[household].orEmpty() || household in pausedHouseholds) return
            val seq = (counters[household] ?: 0) + 1
            counters[household] = seq
            row["limit_history"] = JsonPrimitive(history)
            row["change_seq"] = JsonPrimitive(seq)
            limitHistoryWrites++
        }
        override suspend fun accountRow(table: AccountTable): Row? =
            account["$user/${table.raw}"]?.mapValues { JsonPrimitive(it.value) }
        override suspend fun saveAccountRow(values: Map<String, String>, table: AccountTable) {
            account["$user/${table.raw}"] = values.toMutableMap()
        }
    }
}

private fun Map<String, kotlinx.serialization.json.JsonElement>.str(key: String) =
    (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content

class FakeSettings : SyncEngine.SettingsSource {
    var values = mutableMapOf<AccountTable, Map<String, String>>()
    override fun read(table: AccountTable) = values[table]
    override fun isDefault(table: AccountTable, values: Map<String, String>) = values.values.all { it.isEmpty() || it == "system" || it == "blue" || it == "#007AFF" }
    override fun write(table: AccountTable, values: Map<String, String>) { this.values[table] = values }
}

class Device(val server: FakeServer, val user: String) {
    val files = mutableMapOf<String, ByteArray>()
    private val fileSource = object : de.pasukistudio.elyrabudget.sync.AccountTakeover.ReceiptWriter {
        override fun read(path: String) = files[path]
        override fun write(path: String, data: ByteArray) { files[path] = data }
    }
    /** Die Belegdateien dieses Geräts, auch zum Schreiben. */
    val receiptFiles: de.pasukistudio.elyrabudget.sync.AccountTakeover.ReceiptWriter get() = fileSource
    val store = MemoryStore()
    val repo = de.pasukistudio.elyrabudget.data.Repository(store, receipts = fileSource) { java.time.ZoneId.of("Europe/Berlin") }
    val settings = FakeSettings()
    var state = SyncState()
    /** Die Uhr dieses Geräts; wann eine lokale Änderung entstand. */
    var clock: java.time.Instant = java.time.Instant.parse("2026-12-01T08:00:00Z")
    private fun engine(backend: SyncBackend = server.backend(user)) = SyncEngine(store, backend, settings, fileSource, state, { clock }) { state = it }
    /** Datiert Änderungen ohne Abgleich, wie bei ausgeschaltetem „Automatisch abgleichen“. */
    fun noteChanges() = engine().let { it.noteChanges(); state = it.currentState }
    suspend fun sync(backend: SyncBackend = server.backend(user)) = engine(backend).let { engine ->
        engine.sync().also { state = engine.currentState }
    }
}
