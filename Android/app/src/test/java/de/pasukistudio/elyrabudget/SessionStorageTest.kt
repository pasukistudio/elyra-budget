package de.pasukistudio.elyrabudget

import android.content.SharedPreferences
import de.pasukistudio.elyrabudget.sync.AuthService
import kotlinx.coroutines.runBlocking
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Ein Speicherfehler beim Anmelden darf nicht unbemerkt bleiben. */
class SessionStorageTest {
    private class Prefs(private val writes: Boolean) : SharedPreferences {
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
            override fun commit() = writes
            override fun apply() = Unit
        }
    }

    private val server = OkHttpClient.Builder().addInterceptor { chain ->
        val body = """{"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"id":"u"}}"""
        Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK")
            .body(body.toResponseBody("application/json".toMediaType())).build()
    }.build()

    private fun signIn(writes: Boolean) = AuthService(Prefs(writes), server).also {
        runBlocking { it.verifyCode("test@example.com", "123456") }
    }

    @Test
    fun failedWriteIsReportedAndTheSessionStillWorks() {
        val auth = signIn(writes = false)
        assertTrue(auth.saveFailed.value)
        assertEquals("u", auth.session?.userId)
    }

    @Test
    fun successfulWriteReportsNothing() = assertFalse(signIn(writes = true).saveFailed.value)
}
