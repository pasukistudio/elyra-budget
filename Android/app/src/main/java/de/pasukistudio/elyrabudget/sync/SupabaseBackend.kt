package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.BudgetLimits
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.time.Instant

/** Der Abgleich gegen die Datenbank des Supabase-Projekts über die REST-Schnittstelle. */
class SupabaseBackend(private val auth: AuthService) : SyncBackend {
    private val json = Json { ignoreUnknownKeys = true }
    private val jsonType = "application/json".toMediaType()
    private val pageSize = 1_000

    internal fun url(path: String, block: HttpUrl.Builder.() -> Unit = {}): HttpUrl =
        (Backend.URL + path).toHttpUrl().newBuilder().apply(block).build()

    /** Schickt die Anfrage; bei 401 einmal mit erneuertem Token. */
    internal suspend fun call(build: (token: String) -> Request): String = String(callBytes(build))

    private suspend fun callBytes(build: (token: String) -> Request): ByteArray = withContext(Dispatchers.IO) {
        var token = auth.accessToken()
        var retried = false
        while (true) {
            val request = build(token).newBuilder().header("apikey", Backend.KEY)
                .header("Authorization", "Bearer $token").build()
            auth.http.run(request).use { response ->
                val bytes = response.body?.bytes() ?: ByteArray(0)
                val text = if (response.isSuccessful) "" else String(bytes)
                if (response.code == 401 && !retried) {
                    retried = true
                    token = auth.refresh().accessToken
                    return@use
                }
                if (!response.isSuccessful) {
                    val obj = runCatching { json.parseToJsonElement(text).jsonObject }.getOrNull()
                    throw HttpFailure(
                        response.code,
                        obj?.get("code")?.jsonPrimitive?.contentOrNull,
                        obj?.get("message")?.jsonPrimitive?.contentOrNull ?: Texts.s(R.string.sync_server_error, response.code),
                    )
                }
                return@withContext bytes
            }
        }
        @Suppress("UNREACHABLE_CODE")
        ByteArray(0)
    }

    internal fun parseRows(text: String): List<Row> =
        if (text.isBlank()) emptyList() else json.parseToJsonElement(text).let { (it as JsonArray).map { e -> e.jsonObject } }

    internal fun body(value: JsonElement) = json.encodeToString(JsonElement.serializer(), value).toRequestBody(jsonType)

    override suspend fun householdIds(): List<String> {
        val user = auth.session?.userId ?: throw SyncException(Texts.s(R.string.sync_not_signed_in))
        val text = call {
            Request.Builder().url(url("/rest/v1/household_members") {
                addQueryParameter("select", "household_id")
                addQueryParameter("user_id", "eq.$user")
            }).get().build()
        }
        return parseRows(text).mapNotNull { it.str("household_id") }
    }

    override suspend fun sharedHouseholds(): Set<String> {
        // Ein Mitglied sieht alle Mitglieder seiner Bereiche (Regel „members read members“).
        // Seitenweise: Der Server gibt nur eine begrenzte Zahl von Zeilen je Anfrage.
        val members = mutableListOf<Row>()
        while (true) {
            val text = call {
                Request.Builder().url(url("/rest/v1/household_members") {
                    addQueryParameter("select", "household_id")
                    addQueryParameter("order", "household_id,user_id")
                    addQueryParameter("offset", members.size.toString())
                    addQueryParameter("limit", pageSize.toString())
                }).get().build()
            }
            val page = parseRows(text)
            members += page
            if (page.size < pageSize) break
        }
        return members.mapNotNull { it.str("household_id") }.groupingBy { it }.eachCount().filterValues { it > 1 }.keys
    }

    override suspend fun sequence(household: String): Long {
        val text = call {
            Request.Builder().url(url("/rest/v1/rpc/household_seq"))
                .post(body(buildJsonObject { put("household", JsonPrimitive(household)) })).build()
        }
        return text.trim().toLongOrNull() ?: 0
    }

    override suspend fun rows(table: Table, household: String, after: Long, upTo: Long): List<Row> {
        val result = mutableListOf<Row>()
        // Jede Seite beginnt hinter der letzten Nummer der vorigen. Mit `offset` rückte alles vor, sobald
        // jemand währenddessen eine schon geladene Zeile ändert, und eine Zeile fiele heraus.
        var seen = after
        while (true) {
            val text = call {
                Request.Builder().url(url("/rest/v1/${table.raw}") {
                    addQueryParameter("select", "*")
                    addQueryParameter(table.householdColumn, "eq.$household")
                    addQueryParameter("change_seq", "gt.$seen")
                    addQueryParameter("and", "(change_seq.lte.$upTo)")
                    addQueryParameter("order", "change_seq")
                    addQueryParameter("limit", pageSize.toString())
                }).get().build()
            }
            val page = parseRows(text)
            result += page
            if (page.size < pageSize) return result
            val last = page.last().str("change_seq")?.toLongOrNull()
            if (last == null || last <= seen) throw SyncException(Texts.s(R.string.sync_download_incomplete))
            seen = last
        }
    }

    override suspend fun createHousehold(row: Row) {
        // Ein einfaches insert: Die Mitgliedschaft entsteht erst durch den Trigger.
        suspend fun insert(values: Row) = call {
            Request.Builder().url(url("/rest/v1/${Table.HOUSEHOLDS.raw}"))
                .header("Prefer", "return=minimal")
                .post(body(JsonObject(values))).build()
        }
        try {
            try {
                insert(row)
            } catch (error: HttpFailure) {
                if (!lacksColumn(SyncEngine.CURRENCY_COLUMN, error)) throw error
                // Ein Server ohne die Spalte der Währung: Der Bereich entsteht ohne sie.
                insert(row - SyncEngine.CURRENCY_COLUMN)
            }
        } catch (error: HttpFailure) {
            if (error.code == "23505") throw HouseholdBelongsToSomeoneElse()
            throw error
        }
    }

    // MARK: - Währung je Bereich

    /** Der Server meldet, dass es die Spalte nicht gibt (Postgres `42703`, PostgREST `PGRST204`). */
    private fun lacksColumn(column: String, error: HttpFailure) =
        (error.code == "42703" || error.code == "PGRST204") && error.message.orEmpty().contains(column)

    override suspend fun areaCurrencies(): Map<String, String>? {
        val result = mutableMapOf<String, String>()
        var from = 0
        while (true) {
            val page = try {
                parseRows(
                    call {
                        Request.Builder().url(url("/rest/v1/${Table.HOUSEHOLDS.raw}") {
                            addQueryParameter("select", "id,currency")
                            addQueryParameter("order", "id")
                            addQueryParameter("offset", from.toString())
                            addQueryParameter("limit", pageSize.toString())
                        }).get().build()
                    },
                )
            } catch (error: HttpFailure) {
                // Die Spalte gibt es noch nicht.
                if (lacksColumn(SyncEngine.CURRENCY_COLUMN, error)) return null
                throw error
            }
            for (row in page) {
                val id = row.str("id")
                val code = row.str(SyncEngine.CURRENCY_COLUMN)
                if (id != null && code != null) result[id.lowercase()] = code
            }
            from += page.size
            if (page.size < pageSize) return result
        }
    }

    override suspend fun saveAreaCurrency(code: String, household: String): AreaCurrencyWrite = try {
        call {
            Request.Builder().url(url("/rest/v1/${Table.HOUSEHOLDS.raw}") {
                addQueryParameter("id", "eq.$household")
            }).header("Prefer", "return=minimal")
                .patch(body(buildJsonObject { put(SyncEngine.CURRENCY_COLUMN, JsonPrimitive(code)) })).build()
        }
        AreaCurrencyWrite.SAVED
    } catch (error: HttpFailure) {
        when {
            // Die Regel des Servers lehnt jede andere Person als den Besitzer ab; die Prüfung der Spalte einen unbekannten Code.
            error.code == "P0001" || error.code == "23514" -> AreaCurrencyWrite.NOT_OWNER
            lacksColumn(SyncEngine.CURRENCY_COLUMN, error) || error.status == 403 || error.code == "42501" -> AreaCurrencyWrite.UNAVAILABLE
            else -> throw error
        }
    }

    // MARK: - Limits früherer Monate

    override suspend fun limitHistories(): List<Row>? {
        val result = mutableListOf<Row>()
        while (true) {
            val page = try {
                parseRows(
                    call {
                        Request.Builder().url(url("/rest/v1/${Table.BUDGETS.raw}") {
                            addQueryParameter("select", "id,spending_limit,${BudgetLimits.COLUMN}")
                            addQueryParameter("order", "id")
                            addQueryParameter("offset", result.size.toString())
                            addQueryParameter("limit", pageSize.toString())
                        }).get().build()
                    },
                )
            } catch (error: HttpFailure) {
                // Die Spalte gibt es noch nicht.
                if (lacksColumn(BudgetLimits.COLUMN, error)) return null
                throw error
            }
            result += page
            if (page.size < pageSize) return result
        }
    }

    override suspend fun saveLimitHistory(history: String, budget: String) {
        call {
            Request.Builder().url(url("/rest/v1/${Table.BUDGETS.raw}") {
                addQueryParameter("id", "eq.$budget")
            }).header("Prefer", "return=minimal")
                .patch(body(buildJsonObject { put(BudgetLimits.COLUMN, JsonPrimitive(history)) })).build()
        }
    }

    override suspend fun upsert(rows: List<Row>, table: Table) {
        suspend fun send(rows: List<Row>) = call {
            Request.Builder().url(url("/rest/v1/${table.raw}"))
                .header("Prefer", "resolution=merge-duplicates,return=minimal")
                .post(body(JsonArray(rows.map { JsonObject(it) }))).build()
        }
        try {
            send(rows)
        } catch (error: HttpFailure) {
            if (table != Table.BUDGETS || SyncEngine.BUDGET_END_COLUMNS.none { lacksColumn(it, error) }) throw error
            // Ein Server ohne diese Spalten: Alles andere geht trotzdem hoch.
            send(rows.map { it - SyncEngine.BUDGET_END_COLUMNS })
        }
    }

    override suspend fun markDeleted(ids: List<String>, table: Table) {
        call {
            Request.Builder().url(url("/rest/v1/${table.raw}") {
                addQueryParameter("id", "in.(${ids.joinToString(",")})")
            }).header("Prefer", "return=minimal")
                .patch(body(buildJsonObject { put("deleted_at", JsonPrimitive(Instant.now().toString())) })).build()
        }
    }

    override suspend fun versions(ids: List<String>, table: Table): Map<String, String> {
        val result = mutableMapOf<String, String>()
        // Die IDs stehen in der Adresse, also in Portionen.
        for (portion in ids.chunked(SyncEngine.DELETION_PORTION)) {
            val text = call {
                Request.Builder().url(url("/rest/v1/${table.raw}") {
                    addQueryParameter("select", "id,updated_at")
                    addQueryParameter("id", "in.(${portion.joinToString(",")})")
                }).get().build()
            }
            for (row in parseRows(text)) {
                val id = row.str("id") ?: continue
                val version = row.str("updated_at") ?: continue
                result[id] = version
            }
        }
        return result
    }

    override suspend fun accountRow(table: AccountTable): Row? {
        val user = auth.session?.userId ?: throw SyncException(Texts.s(R.string.sync_not_signed_in))
        val text = call {
            Request.Builder().url(url("/rest/v1/${table.raw}") {
                addQueryParameter("select", "*")
                addQueryParameter("id", "eq.$user")
            }).get().build()
        }
        return parseRows(text).firstOrNull()
    }

    override suspend fun saveAccountRow(values: Map<String, String>, table: AccountTable) {
        val user = auth.session?.userId ?: throw SyncException(Texts.s(R.string.sync_not_signed_in))
        val row = buildJsonObject {
            put("id", JsonPrimitive(user))
            for ((key, value) in values) put(key, JsonPrimitive(value))
        }
        call {
            Request.Builder().url(url("/rest/v1/${table.raw}"))
                .header("Prefer", "resolution=merge-duplicates,return=minimal")
                .post(body(row)).build()
        }
    }

    // MARK: - Reihenfolge und Archiv je Person

    private fun lacksAreaPrefs(error: HttpFailure) = error.code == "42P01" || error.code == "PGRST205"

    override suspend fun areaPrefs(): List<Row>? = try {
        // Die Zugriffsregeln lassen nur die eigenen Zeilen übrig.
        parseRows(call { Request.Builder().url(url("/rest/v1/user_area_prefs") { addQueryParameter("select", "*") }).get().build() })
    } catch (error: HttpFailure) {
        if (lacksAreaPrefs(error)) null else throw error
    }

    override suspend fun saveAreaPrefs(rows: List<Row>): Boolean {
        val user = auth.session?.userId ?: throw SyncException(Texts.s(R.string.sync_not_signed_in))
        val full = rows.map { row -> JsonObject(row + ("user_id" to JsonPrimitive(user))) }
        return try {
            call {
                Request.Builder().url(url("/rest/v1/user_area_prefs"))
                    .header("Prefer", "resolution=merge-duplicates,return=minimal")
                    .post(body(JsonArray(full))).build()
            }
            true
        } catch (error: HttpFailure) {
            if (lacksAreaPrefs(error)) false else throw error
        }
    }

    // MARK: - Belege

    override suspend fun uploadReceipt(data: ByteArray, path: String) {
        try {
            callBytes {
                Request.Builder().url(url("/storage/v1/object/receipts/$path"))
                    .header("x-upsert", "true")
                    .post(data.toRequestBody(ReceiptPath.contentType(data).toMediaType())).build()
            }
        } catch (error: HttpFailure) {
            if (error.status == 413 || error.status == 403 || error.message.orEmpty().contains("row-level security")) {
                throw ReceiptRefused()
            }
            throw error
        }
    }

    override suspend fun downloadReceipt(path: String): ByteArray? = try {
        callBytes { Request.Builder().url(url("/storage/v1/object/authenticated/receipts/$path")).get().build() }
    } catch (error: HttpFailure) {
        if (error.status == 404 || error.message.orEmpty().contains("not found", ignoreCase = true)) null else throw error
    }

    override suspend fun deleteReceipts(paths: List<String>) {
        call {
            Request.Builder().url(url("/storage/v1/object/receipts"))
                .delete(body(buildJsonObject { put("prefixes", JsonArray(paths.map { JsonPrimitive(it) })) })).build()
        }
    }

    // MARK: - Konto löschen

    /** Löscht das Konto samt der Bereiche, die der Person allein gehören (`delete_account`). */
    suspend fun deleteAccount() {
        call {
            Request.Builder().url(url("/rest/v1/rpc/delete_account"))
                .post(body(JsonObject(emptyMap()))).build()
        }
    }

    /** Bereiche, in denen niemand sonst Mitglied ist; ihre Dateien gehen mit dem Konto. Nur lesend. */
    suspend fun soleMemberHouseholds(): List<String> = householdIds().filter { household ->
        parseRows(
            call {
                Request.Builder().url(url("/rest/v1/household_members") {
                    addQueryParameter("select", "user_id")
                    addQueryParameter("household_id", "eq.$household")
                }).get().build()
            },
        ).size == 1
    }

    /** Entfernt jede Belegdatei eines Bereichs. */
    suspend fun deleteReceiptsOf(household: String) {
        // Ein Ordner je Buchung; wiederholen, bis nichts mehr da ist.
        while (true) {
            val paths = mutableListOf<String>()
            for (folder in listStorage(household)) {
                for (file in listStorage("$household/$folder")) paths += "$household/$folder/$file"
            }
            if (paths.isEmpty()) break
            val removed = call {
                Request.Builder().url(url("/storage/v1/object/receipts"))
                    .delete(body(buildJsonObject { put("prefixes", JsonArray(paths.map { JsonPrimitive(it) })) }))
                    .build()
            }
            // Dateien, die der Server nicht entfernen lässt, meldet er nicht als Fehler;
            // ohne Fortschritt würde das nie enden.
            if (parseRows(removed).isEmpty()) throw SyncException(Texts.s(R.string.sync_receipts_not_removed))
        }
    }

    /** Meldet dem Server, dass die Dateien entfernt sind (löscht seinen Merkzettel). */
    suspend fun finishAccountDeletion() {
        call {
            Request.Builder().url(url("/rest/v1/rpc/finish_account_deletion"))
                .post(body(JsonObject(emptyMap()))).build()
        }
    }

    internal suspend fun listStorage(prefix: String): List<String> {
        val text = call {
            Request.Builder().url(url("/storage/v1/object/list/receipts"))
                .post(body(buildJsonObject {
                    put("prefix", JsonPrimitive(prefix))
                    put("limit", JsonPrimitive(1000))
                })).build()
        }
        return parseRows(text).mapNotNull { it.str("name") }
    }

    // MARK: - Teilen

    /** Tritt mit einem Einladungscode einem Haushalt bei; gibt dessen ID zurück. */
    override suspend fun sharingStatus(household: String): SharingStatus? = parseRows(
        call {
            Request.Builder().url(url("/rest/v1/rpc/sharing_status"))
                .post(body(buildJsonObject { put("household", JsonPrimitive(household.lowercase())) })).build()
        },
    ).firstOrNull()?.let(SharingStatus::of)

    suspend fun acceptInvitation(code: String): String {
        val text = call {
            Request.Builder().url(url("/rest/v1/rpc/accept_invitation"))
                .post(body(buildJsonObject { put("code", JsonPrimitive(Invitation.normalize(code))) })).build()
        }
        return text.trim().trim('"')
    }

    /** Legt einen Einladungscode an (sieben Tage, eine Person); nur der Besitzer darf das. */
    suspend fun createInvitation(household: String): String {
        val code = Invitation.makeCode()
        call {
            Request.Builder().url(url("/rest/v1/household_invitations"))
                .header("Prefer", "return=minimal")
                .post(body(buildJsonObject {
                    put("household_id", JsonPrimitive(household))
                    put("code_hash", JsonPrimitive(Invitation.hash(code)))
                })).build()
        }
        return code
    }

    /** Macht alle noch nicht benutzten Codes des Bereichs ungültig; nur der Besitzer darf das. */
    suspend fun revokeInvitations(household: String) {
        call {
            Request.Builder().url(url("/rest/v1/household_invitations") {
                addQueryParameter("household_id", "eq.$household")
                addQueryParameter("accepted_at", "is.null")
            }).header("Prefer", "return=minimal").delete().build()
        }
    }
}

/** Einladungscodes wie `HouseholdInvitation` in der iOS-App; nur der Hash erreicht die Datenbank. */
object Invitation {
    private const val ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

    fun makeCode(): String {
        val random = java.security.SecureRandom()
        return (0 until 12).map { ALPHABET[random.nextInt(ALPHABET.length)] }
            .chunked(4).joinToString("-") { it.joinToString("") }
    }

    /**
     * Legt den Code erst an, wenn der Bereich im Konto ist. Ein Abgleich, der schon lief, angehalten
     * wurde oder scheiterte, ließe sonst einen Code für einen Bereich zurück, dem noch niemand beitreten kann.
     */
    suspend fun afterUpload(
        household: String,
        sync: suspend () -> Unit,
        households: suspend () -> List<String>,
        create: suspend (String) -> String,
    ): String {
        sync()
        if (households().none { it.equals(household, ignoreCase = true) }) throw InvitationNotUploaded()
        return create(household)
    }

    fun normalize(code: String): String = code.uppercase().filter { it in ALPHABET }

    fun hash(code: String): String =
        java.security.MessageDigest.getInstance("SHA-256").digest(normalize(code).toByteArray())
            .joinToString("") { "%02x".format(it) }
}

/** Der Bereich ist noch nicht im Konto, wie `InvitationError.notUploaded` in der iOS-App. */
class InvitationNotUploaded : IllegalStateException(
    Texts.s(R.string.sync_invitation_not_uploaded),
)
