package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * Verbindung zum Supabase-Projekt. Der veröffentlichte Schlüssel ist für die
 * App bestimmt; den Zugriff begrenzen die Zeilenregeln in der Datenbank. Ein
 * geheimer Schlüssel darf hier nie stehen.
 */
object Backend {
    const val URL = "https://kebnrmyeyirwlpepqgxu.supabase.co"
    const val KEY = "sb_publishable_16orqtxhf0ZZpMjrUS9hdg_kZnoFbIj"
    const val REDIRECT = "elyrabudget://login"
}

class HttpFailure(val status: Int, val code: String?, message: String) : Exception(message)

/** Die Zugriffsregeln der Datenbank haben abgelehnt. */
val Throwable.isAccessRefusal: Boolean get() = this is HttpFailure && code == "42501"

data class Session(
    val accessToken: String,
    val refreshToken: String,
    val expiresAt: Long,
    val userId: String,
    val email: String?,
)

/** Ein Aufruf mit OkHttp als Coroutine. */
suspend fun OkHttpClient.run(request: Request): Response = suspendCancellableCoroutine { continuation ->
    val call = newCall(request)
    continuation.invokeOnCancellation { call.cancel() }
    call.enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)
        override fun onResponse(call: Call, response: Response) = continuation.resume(response)
    })
}

/** Anmeldung und Sitzung. */
class AuthService internal constructor(private val prefs: SharedPreferences, val http: OkHttpClient) {
    constructor(context: Context, http: OkHttpClient = defaultClient()) :
        this(context.getSharedPreferences("session", Context.MODE_PRIVATE), http)

    /** Wahr, wenn eine Sitzung nicht auf dem Gerät gespeichert werden konnte; sie gilt dann nur bis zum Neustart. */
    val saveFailed = MutableStateFlow(false)
    private val json = Json { ignoreUnknownKeys = true }
    private val refreshLock = Mutex()
    private val jsonType = "application/json".toMediaType()

    var session: Session? = load()
        private set

    private fun load(): Session? {
        val access = prefs.getString("access", null) ?: return null
        val refresh = prefs.getString("refresh", null) ?: return null
        val user = prefs.getString("user", null) ?: return null
        return Session(access, refresh, prefs.getLong("expires", 0), user, prefs.getString("email", null))
    }

    private fun store(value: Session?) {
        session = value
        val editor = prefs.edit()
        if (value == null) editor.clear() else editor
            .putString("access", value.accessToken)
            .putString("refresh", value.refreshToken)
            .putLong("expires", value.expiresAt)
            .putString("user", value.userId)
            .putString("email", value.email)
        // `commit` statt `apply`: Nur so erfahren wir, ob das Schreiben gelungen ist.
        val saved = editor.commit()
        if (!saved) android.util.Log.e("Anmeldung", "Sitzung konnte nicht gespeichert werden")
        saveFailed.value = value != null && !saved
    }

    private fun base(path: String) = Backend.URL + path

    private fun post(path: String, body: JsonObject, token: String? = null): Request =
        Request.Builder().url(base(path))
            .header("apikey", Backend.KEY)
            .header("Authorization", "Bearer ${token ?: Backend.KEY}")
            .post(json.encodeToString(JsonObject.serializer(), body).toRequestBody(jsonType))
            .build()

    private suspend fun send(request: Request): JsonObject = withContext(Dispatchers.IO) {
        http.run(request).use { response ->
            val text = response.body?.string().orEmpty()
            if (!response.isSuccessful) throw failure(response.code, text)
            if (text.isBlank()) JsonObject(emptyMap()) else json.parseToJsonElement(text).jsonObject
        }
    }

    /** Schickt einen Einmal-Code an die Adresse. */
    suspend fun requestCode(email: String) {
        send(post("/auth/v1/otp", buildJsonObject {
            put("email", JsonPrimitive(email.trim()))
            put("create_user", JsonPrimitive(true))
        }))
    }

    suspend fun verifyCode(email: String, code: String) {
        val result = send(post("/auth/v1/verify", buildJsonObject {
            put("type", JsonPrimitive("email"))
            put("email", JsonPrimitive(email.trim()))
            put("token", JsonPrimitive(code.trim()))
        }))
        store(parseSession(result))
    }

    /** Adresse für die Anmeldung im Browser, zum Beispiel mit Apple. */
    fun oauthUrl(provider: String): Uri =
        Uri.parse(base("/auth/v1/authorize")).buildUpon()
            .appendQueryParameter("provider", provider)
            .appendQueryParameter("redirect_to", Backend.REDIRECT)
            .build()

    /** Übernimmt die Rückgabe des Browsers (`elyrabudget://login#access_token=...`). */
    suspend fun completeOAuth(callback: Uri) {
        val params = (callback.fragment ?: callback.query).orEmpty()
            .split("&").mapNotNull { part ->
                part.split("=", limit = 2).takeIf { it.size == 2 }?.let { it[0] to Uri.decode(it[1]) }
            }.toMap()
        params["error_description"]?.let { throw SyncException(it) }
        val access = params["access_token"] ?: throw SyncException(Texts.s(R.string.sync_login_incomplete))
        val refresh = params["refresh_token"] ?: throw SyncException(Texts.s(R.string.sync_login_incomplete))
        // Den Benutzer fragt der Server, dem Token allein vertrauen wir nicht.
        val user = withContext(Dispatchers.IO) {
            http.run(
                Request.Builder().url(base("/auth/v1/user")).header("apikey", Backend.KEY)
                    .header("Authorization", "Bearer $access").build(),
            ).use { response ->
                val text = response.body?.string().orEmpty()
                if (!response.isSuccessful) throw failure(response.code, text)
                json.parseToJsonElement(text).jsonObject
            }
        }
        val expires = params["expires_in"]?.toLongOrNull() ?: 3600
        store(
            Session(
                access, refresh, System.currentTimeMillis() / 1000 + expires,
                user["id"]!!.jsonPrimitive.content, user["email"]?.jsonPrimitive?.contentOrNull,
            ),
        )
    }

    private fun parseSession(obj: JsonObject): Session {
        val user = obj["user"]?.jsonObject ?: throw SyncException(Texts.s(R.string.sync_no_user))
        val expires = obj["expires_at"]?.jsonPrimitive?.contentOrNull?.toLongOrNull()
            ?: (System.currentTimeMillis() / 1000 + (obj["expires_in"]?.jsonPrimitive?.contentOrNull?.toLongOrNull() ?: 3600))
        return Session(
            obj["access_token"]!!.jsonPrimitive.content,
            obj["refresh_token"]!!.jsonPrimitive.content,
            expires,
            user["id"]!!.jsonPrimitive.content,
            user["email"]?.jsonPrimitive?.contentOrNull,
        )
    }

    /** Ein gültiges Zugriffstoken; erneuert es kurz vor dem Ablauf. */
    suspend fun accessToken(): String {
        val current = session ?: throw SyncException(Texts.s(R.string.sync_not_signed_in))
        if (current.expiresAt - 60 > System.currentTimeMillis() / 1000) return current.accessToken
        return refresh(current).accessToken
    }

    suspend fun refresh(stale: Session? = session): Session = refreshLock.withLock {
        // Hat ein anderer Aufruf schon erneuert, reicht dessen Ergebnis.
        val current = session ?: throw SyncException(Texts.s(R.string.sync_not_signed_in))
        if (stale != null && current.accessToken != stale.accessToken) return current
        val result = try {
            send(post("/auth/v1/token?grant_type=refresh_token", buildJsonObject {
                put("refresh_token", JsonPrimitive(current.refreshToken))
            }))
        } catch (error: HttpFailure) {
            // Das Token ist abgelaufen oder widerrufen: neu anmelden.
            if (error.status in 400..401) store(null)
            throw error
        }
        parseSession(result).also { store(it) }
    }

    suspend fun signOut() {
        val current = session
        store(null)
        if (current != null) runCatching {
            send(post("/auth/v1/logout?scope=local", JsonObject(emptyMap()), current.accessToken))
        }
    }

    private fun failure(status: Int, body: String): HttpFailure {
        val obj = runCatching { json.parseToJsonElement(body).jsonObject }.getOrNull()
        val message = obj?.get("msg")?.jsonPrimitive?.contentOrNull
            ?: obj?.get("message")?.jsonPrimitive?.contentOrNull
            ?: obj?.get("error_description")?.jsonPrimitive?.contentOrNull
            ?: Texts.s(R.string.sync_server_error, status)
        val code = obj?.get("code")?.jsonPrimitive?.contentOrNull
            ?: obj?.get("error_code")?.jsonPrimitive?.contentOrNull
        return HttpFailure(status, code, message)
    }

    companion object {
        fun defaultClient(): OkHttpClient = OkHttpClient.Builder()
            .callTimeout(60, TimeUnit.SECONDS)
            .build()
    }
}
