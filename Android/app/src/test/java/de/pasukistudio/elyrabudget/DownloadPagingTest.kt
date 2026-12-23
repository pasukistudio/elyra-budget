package de.pasukistudio.elyrabudget

import android.content.SharedPreferences
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.sync.AuthService
import de.pasukistudio.elyrabudget.sync.SupabaseBackend
import de.pasukistudio.elyrabudget.sync.SyncException
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Ein gestellter Server: Jede Anfrage beantwortet [answer], nichts geht ins Netz. */
internal class StubbedAuth(answer: (HttpUrl) -> String = { "" }) {
    val requests = mutableListOf<HttpUrl>()
    private val client = OkHttpClient.Builder().addInterceptor { chain ->
        val url = chain.request().url
        requests += url
        val body = if (url.encodedPath == "/auth/v1/verify") {
            """{"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"id":"u"}}"""
        } else {
            answer(url)
        }
        Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK")
            .body(body.toResponseBody("application/json".toMediaType())).build()
    }.build()

    val auth = AuthService(EmptyPrefs, client).also { runBlocking { it.verifyCode("test@example.com", "123456") } }
}

/** Speichert nichts; die Sitzung lebt nur im Dienst. */
private object EmptyPrefs : SharedPreferences {
    override fun getString(key: String?, defValue: String?) = defValue
    override fun getLong(key: String?, defValue: Long) = defValue
    override fun getAll(): MutableMap<String, *> = mutableMapOf<String, Any>()
    override fun getStringSet(key: String?, defValues: MutableSet<String>?) = defValues
    override fun getInt(key: String?, defValue: Int) = defValue
    override fun getFloat(key: String?, defValue: Float) = defValue
    override fun getBoolean(key: String?, defValue: Boolean) = defValue
    override fun contains(key: String?) = false
    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
        override fun putString(key: String?, value: String?) = this
        override fun putStringSet(key: String?, values: MutableSet<String>?) = this
        override fun putInt(key: String?, value: Int) = this
        override fun putLong(key: String?, value: Long) = this
        override fun putFloat(key: String?, value: Float) = this
        override fun putBoolean(key: String?, value: Boolean) = this
        override fun remove(key: String?) = this
        override fun clear() = this
        override fun commit() = true
        override fun apply() = Unit
    }
}

/** Herunterladen in Seiten (#500). */
class DownloadPagingTest {
    /** Antwortet wie PostgREST auf `change_seq`, `limit` und `offset`. */
    private class Rows(count: Int) {
        val seq = (1..count).associate { "row$it" to it.toLong() }.toMutableMap()
        var pages = 0
        /** Läuft nach der ersten Seite. */
        var between: () -> Unit = {}

        fun answer(url: HttpUrl): String {
            val after = url.queryParameter("change_seq")!!.removePrefix("gt.").toLong()
            val upTo = url.queryParameter("and")!!.removePrefix("(change_seq.lte.").removeSuffix(")").toLong()
            val page = seq.entries.filter { it.value > after && it.value <= upTo }.sortedBy { it.value }
                .drop(url.queryParameter("offset")?.toInt() ?: 0).take(url.queryParameter("limit")!!.toInt())
                .joinToString(",", "[", "]") { """{"id":"${it.key}","change_seq":${it.value}}""" }
            if (pages++ == 0) between()
            return page
        }
    }

    private fun download(server: Rows, upTo: Long) = runBlocking {
        SupabaseBackend(StubbedAuth(server::answer).auth).rows(Table.TRANSACTIONS, "h", 0, upTo)
    }

    @Test
    fun aRowChangedBetweenPagesHidesNoOtherRow() {
        val server = Rows(2_500)
        // Eine Zeile der ersten Seite wird geändert und bekommt eine Nummer hinter `upTo`.
        server.between = { server.seq["row10"] = 2_501 }
        val ids = download(server, 2_500).map { it.id() }.toSet()
        assertEquals(emptyList<String>(), (1..2_500).map { "row$it" }.filterNot(ids::contains))
    }

    @Test
    fun exactlyOneFullPage() {
        val server = Rows(1_000)
        assertEquals(1_000, download(server, 1_000).size)
        assertEquals(2, server.pages)
    }

    /** Ohne wachsende Nummer liefe das Blättern endlos. */
    @Test
    fun aPageWithoutGrowingNumbersFails() {
        var calls = 0
        val stub = StubbedAuth {
            check(++calls < 5) { "Endlosschleife" }
            (1..1_000).joinToString(",", "[", "]") { n -> """{"id":"row$n"}""" }
        }
        val error = runCatching { runBlocking { SupabaseBackend(stub.auth).rows(Table.TRANSACTIONS, "h", 0, 5) } }.exceptionOrNull()
        assertTrue(error.toString(), error is SyncException)
    }
}
