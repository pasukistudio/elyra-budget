package de.pasukistudio.elyrabudget

import android.content.Context
import de.pasukistudio.elyrabudget.sync.AccountTable
import de.pasukistudio.elyrabudget.sync.SyncEngine
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/** Die Einstellungen der App. Name, Darstellung und Farbe folgen dem Konto, der Rest bleibt hier. */
class AppSettings(context: Context) : SyncEngine.SettingsSource {
    private val prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    /** Schalter der Benachrichtigungen; bleiben auf dem Gerät. */
    val notifications = de.pasukistudio.elyrabudget.notify.NotificationPrefs(context)

    data class Values(
        val name: String = "",
        val appearance: String = "system",
        val accent: String = "blue",
        val customHex: String = "#007AFF",
        val currency: String = "EUR",
    )

    private val _values = MutableStateFlow(load())
    val values: StateFlow<Values> = _values

    private fun load() = Values(
        name = prefs.getString("name", "") ?: "",
        appearance = prefs.getString("appearance", "system") ?: "system",
        accent = prefs.getString("accent", "blue") ?: "blue",
        customHex = prefs.getString("custom_hex", "#007AFF") ?: "#007AFF",
        currency = prefs.getString("currency", "EUR") ?: "EUR",
    )

    fun update(change: Values.() -> Values) {
        val new = _values.value.change()
        prefs.edit().putString("name", new.name).putString("appearance", new.appearance)
            .putString("accent", new.accent).putString("custom_hex", new.customHex).putString("currency", new.currency).apply()
        _values.value = new
    }

    override fun read(table: AccountTable): Map<String, String> {
        val v = _values.value
        return when (table) {
            AccountTable.PROFILES -> mapOf("display_name" to v.name)
            AccountTable.USER_SETTINGS -> mapOf(
                "appearance" to v.appearance, "accent_color" to v.accent, "custom_accent_hex" to v.customHex,
            )
        }
    }

    override fun isDefault(table: AccountTable, values: Map<String, String>): Boolean {
        val untouched = Values()
        return when (table) {
            AccountTable.PROFILES -> values["display_name"] == untouched.name
            AccountTable.USER_SETTINGS -> values["appearance"] == untouched.appearance &&
                values["accent_color"] == untouched.accent && values["custom_accent_hex"] == untouched.customHex
        }
    }

    override fun write(table: AccountTable, values: Map<String, String>) {
        update {
            when (table) {
                AccountTable.PROFILES -> copy(name = values["display_name"] ?: name)
                AccountTable.USER_SETTINGS -> copy(
                    appearance = values["appearance"]?.takeIf { it.isNotEmpty() } ?: appearance,
                    accent = values["accent_color"]?.takeIf { it.isNotEmpty() } ?: accent,
                    customHex = values["custom_accent_hex"]?.takeIf { it.isNotEmpty() } ?: customHex,
                )
            }
        }
    }

    /** Wem die lokalen Daten zuletzt gehörten, damit sie nicht in ein fremdes Konto wandern. */
    var dataOwner: String?
        get() = prefs.getString("data_owner", null)
        set(value) { prefs.edit().putString("data_owner", value).apply() }

    /** Abgleich nach jeder Änderung. */
    var autoSync: Boolean
        get() = prefs.getBoolean("auto_sync", true)
        set(value) { prefs.edit().putBoolean("auto_sync", value).apply() }

    /** Ob die Einführung durchlaufen oder übersprungen wurde. */
    var onboardingDone: Boolean
        get() = prefs.getBoolean("onboarding_done", false)
        set(value) { prefs.edit().putBoolean("onboarding_done", value).apply() }

    /** Der Monat, für den der Hinweis auf die Monatsauswertung ausgeblendet wurde, etwa "2026-12". */
    var dismissedReview: String
        get() = prefs.getString("dismissed_review", "") ?: ""
        set(value) { prefs.edit().putString("dismissed_review", value).apply() }

    /** Wie oft die App gestartet wurde, für die Bewertungsabfrage. */
    var launchCount: Int
        get() = prefs.getInt("launch_count", 0)
        set(value) { prefs.edit().putInt("launch_count", value).apply() }

    /** Erster Start und letzte Bewertungsabfrage in Millisekunden; 0 heißt nie. */
    var reviewFirstSeen: Long
        get() = prefs.getLong("review_first_seen", 0)
        set(value) { prefs.edit().putLong("review_first_seen", value).apply() }

    var reviewLastAsked: Long
        get() = prefs.getLong("review_last_asked", 0)
        set(value) { prefs.edit().putLong("review_last_asked", value).apply() }

    /** Die Version, für die "Was ist neu" zuletzt gezeigt wurde. */
    var whatsNewSeen: String
        get() = prefs.getString("whats_new_seen", "") ?: ""
        set(value) { prefs.edit().putString("whats_new_seen", value).apply() }
}
