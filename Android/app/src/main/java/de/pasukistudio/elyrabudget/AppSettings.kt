package de.pasukistudio.elyrabudget

import android.content.Context
import de.pasukistudio.elyrabudget.data.AreaCurrencyMigration
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.LastUsedBudget
import de.pasukistudio.elyrabudget.data.OverviewCardLayout
import de.pasukistudio.elyrabudget.data.RowStore
import de.pasukistudio.elyrabudget.data.Table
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
        /** Der Standard für neue Bereiche. Der Wert hier ist der des Servers für ein Konto ohne Wahl (Euro); eine neue Installation nimmt beim Laden die Währung der Region. */
        val currency: String = Currencies.DEFAULT,
    )

    private val _values = MutableStateFlow(load())
    val values: StateFlow<Values> = _values

    private fun load() = Values(
        name = prefs.getString("name", "") ?: "",
        appearance = prefs.getString("appearance", "system") ?: "system",
        accent = prefs.getString("accent", "blue") ?: "blue",
        customHex = prefs.getString("custom_hex", "#007AFF") ?: "#007AFF",
        currency = Currencies.valid(prefs.getString("currency", null)) ?: Currencies.regionDefault(),
    )

    fun update(change: Values.() -> Values) {
        val new = _values.value.change()
        prefs.edit().putString("name", new.name).putString("appearance", new.appearance)
            .putString("accent", new.accent).putString("custom_hex", new.customHex).putString("currency", new.currency).apply()
        _values.value = new
    }

    override fun read(table: AccountTable): Map<String, String> = columns(_values.value, table)

    override fun isDefault(table: AccountTable, values: Map<String, String>): Boolean = isUntouched(table, values)

    override fun untouched(table: AccountTable): Map<String, String> = columns(Values(), table)

    override fun write(table: AccountTable, values: Map<String, String>) {
        update { this.merged(table, values) }
    }

    companion object {
        /** Die Spalten des Kontos zu den Werten, wie sie der Abgleich liest. */
        fun columns(v: Values, table: AccountTable): Map<String, String> = when (table) {
            AccountTable.PROFILES -> mapOf("display_name" to v.name)
            AccountTable.USER_SETTINGS -> mapOf(
                "appearance" to v.appearance, "accent_color" to v.accent, "custom_accent_hex" to v.customHex,
                "currency" to v.currency,
            )
        }

        fun isUntouched(table: AccountTable, values: Map<String, String>): Boolean = values == columns(Values(), table)

        /** Die Werte nach dem Übernehmen von Spalten des Kontos; leere und unbekannte Werte ändern nichts. */
        fun Values.merged(table: AccountTable, values: Map<String, String>): Values = when (table) {
            AccountTable.PROFILES -> copy(name = values["display_name"] ?: name)
            AccountTable.USER_SETTINGS -> copy(
                appearance = values["appearance"]?.takeIf { it.isNotEmpty() } ?: appearance,
                accent = values["accent_color"]?.takeIf { it.isNotEmpty() } ?: accent,
                customHex = values["custom_accent_hex"]?.takeIf { it.isNotEmpty() } ?: customHex,
                // Eine Währung, die diese App nicht kennt, bleibt, wie sie ist.
                currency = Currencies.valid(values["currency"]) ?: currency,
            )
        }

        /** Die Währung aus dem Speicher, auch für Teile der App ohne Oberfläche (Mitteilungen im Hintergrund). */
        fun storedCurrency(context: Context): String =
            Currencies.valid(context.applicationContext.getSharedPreferences("settings", Context.MODE_PRIVATE).getString("currency", null))
                ?: Currencies.regionDefault()
    }

    /** Die vorhandenen Bereiche haben die bisherige Währung der Person übernommen (einmalig, siehe [migrateAreaCurrency]). */
    var areaCurrencyMigrated: Boolean
        get() = prefs.getBoolean("area_currency_migrated_v1", false)
        set(value) { prefs.edit().putBoolean("area_currency_migrated_v1", value).apply() }

    /**
     * Vor der Währung je Bereich galt die eigene Währung der Person für alle Bereiche; eine Installation ohne
     * gespeicherte Wahl rechnete in Euro. Jeder vorhandene Bereich übernimmt sie einmal. Ein leerer Speicher ist
     * eine neue Installation: nichts zu übernehmen, ihre Bereiche entstehen mit der Währung der Region.
     * Gibt zurück, ob Bereiche geändert wurden.
     */
    fun migrateAreaCurrency(store: RowStore): Boolean {
        if (areaCurrencyMigrated) return false
        val stored = Currencies.valid(prefs.getString("currency", null))
        val own = stored ?: Currencies.DEFAULT
        if (stored == null && store.all(Table.HOUSEHOLDS).isNotEmpty()) update { copy(currency = own) }
        return AreaCurrencyMigration.assignOwnCurrencyToAreas(store, own, { areaCurrencyMigrated }, { areaCurrencyMigrated = true })
    }

    private val _overviewCards = MutableStateFlow(OverviewCardLayout.parse(prefs.getString(OverviewCardLayout.STORAGE_KEY, null)))

    /** Reihenfolge und Sichtbarkeit der Karten der Übersicht; nur auf diesem Gerät. */
    val overviewCards: StateFlow<OverviewCardLayout> = _overviewCards

    fun setOverviewCards(layout: OverviewCardLayout) {
        prefs.edit().putString(OverviewCardLayout.STORAGE_KEY, layout.json).apply()
        _overviewCards.value = layout
    }

    /** Das Budget, das eine neue Buchung im Bereich vorschlägt: das zuletzt benutzte, wenn es noch aktiv ist. */
    fun lastUsedBudget(household: String, budgets: List<Budget>): Budget? =
        LastUsedBudget.proposal(prefs.getString(LastUsedBudget.key(household), null), household, budgets)

    /** Nach dem Anlegen einer Buchung; auch „Ohne Budget“ (null) wird gemerkt, dann gibt es keinen Vorschlag. */
    fun rememberUsedBudget(household: String, budgetId: String?) {
        prefs.edit().putString(LastUsedBudget.key(household), budgetId).apply()
    }

    /** Wem die lokalen Daten zuletzt gehörten, damit sie nicht in ein fremdes Konto wandern. */
    var dataOwner: String?
        get() = prefs.getString("data_owner", null)
        set(value) { prefs.edit().putString("data_owner", value).apply() }

    /** Wann zuletzt ohne Fehler abgeglichen wurde; null ohne Konto oder vor dem ersten Mal. */
    var lastSync: Long?
        get() = prefs.getLong("last_sync", 0).takeIf { it > 0 }
        set(value) { prefs.edit().putLong("last_sync", value ?: 0).apply() }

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

    /** Ob die Aufforderung zum Monatsbudget für diesen Schlüssel (Bereich und Monat) schon gezeigt wurde. */
    fun monthlyPromptShown(key: String): Boolean = prefs.getBoolean("monthly_prompt.$key", false)
    fun markMonthlyPrompt(key: String) { prefs.edit().putBoolean("monthly_prompt.$key", true).apply() }
}
