package de.pasukistudio.elyrabudget.notify

import android.content.Context
import de.pasukistudio.elyrabudget.AppSettings
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.time.LocalDate

/** Die Schalter der Benachrichtigungen. Bleiben auf dem Gerät und werden nicht abgeglichen. */
class NotificationPrefs(context: Context) {
    private val context = context.applicationContext
    private val prefs = context.applicationContext.getSharedPreferences("notify_settings", Context.MODE_PRIVATE)
    private val _values = MutableStateFlow(load())
    val values: StateFlow<NotifyConfig> = _values

    private fun load(): NotifyConfig {
        val d = NotifyConfig()
        return NotifyConfig(
            budget = prefs.getBoolean("budget", d.budget),
            savingsContribution = prefs.getBoolean("savings_contribution", d.savingsContribution),
            syncError = prefs.getBoolean("sync_error", d.syncError),
            goalCompletion = prefs.getBoolean("goal_completion", d.goalCompletion),
            bookingFailure = prefs.getBoolean("booking_failure", d.bookingFailure),
            monthlySummary = prefs.getBoolean("monthly_summary", d.monthlySummary),
            forecastRisk = prefs.getBoolean("forecast_risk", d.forecastRisk),
            overdueFixedCost = prefs.getBoolean("overdue_fixed_cost", d.overdueFixedCost),
            syncRecovery = prefs.getBoolean("sync_recovery", d.syncRecovery),
            unusualExpense = prefs.getBoolean("unusual_expense", d.unusualExpense),
            dailyDigest = prefs.getBoolean("daily_digest", d.dailyDigest),
            quietEnabled = prefs.getBoolean("quiet_enabled", d.quietEnabled),
            quietStart = prefs.getInt("quiet_start", d.quietStart).coerceIn(0, 23),
            quietEnd = prefs.getInt("quiet_end", d.quietEnd).coerceIn(0, 23),
            currency = AppSettings.storedCurrency(context),
        )
    }

    /** Liest neu, falls ein anderer Teil der App (etwa ein Empfänger) geschrieben hat. */
    fun reload(): NotifyConfig = load().also { _values.value = it }

    fun update(change: NotifyConfig.() -> NotifyConfig) {
        val new = _values.value.change().let { it.copy(quietStart = it.quietStart.coerceIn(0, 23), quietEnd = it.quietEnd.coerceIn(0, 23)) }
        prefs.edit()
            .putBoolean("budget", new.budget)
            .putBoolean("savings_contribution", new.savingsContribution)
            .putBoolean("sync_error", new.syncError)
            .putBoolean("goal_completion", new.goalCompletion)
            .putBoolean("booking_failure", new.bookingFailure)
            .putBoolean("monthly_summary", new.monthlySummary)
            .putBoolean("forecast_risk", new.forecastRisk)
            .putBoolean("overdue_fixed_cost", new.overdueFixedCost)
            .putBoolean("sync_recovery", new.syncRecovery)
            .putBoolean("unusual_expense", new.unusualExpense)
            .putBoolean("daily_digest", new.dailyDigest)
            .putBoolean("quiet_enabled", new.quietEnabled)
            .putInt("quiet_start", new.quietStart)
            .putInt("quiet_end", new.quietEnd)
            .apply()
        _values.value = new
    }
}

/** Was die Meldungen sich merken: bereits gezeigte, geplante, letzter Pro-Stand, Abgleichfehler. */
class NotifyState(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("notify_state", Context.MODE_PRIVATE)

    fun isDone(key: String) = prefs.contains("done.$key")

    fun markDone(key: String, today: LocalDate = LocalDate.now()) {
        prefs.edit().putLong("done.$key", today.toEpochDay()).apply()
    }

    fun clearDone(key: String) {
        prefs.edit().remove("done.$key").apply()
    }

    /** Vergisst Einträge, die älter als 400 Tage sind. */
    fun prune(today: LocalDate = LocalDate.now()) {
        val limit = today.toEpochDay() - 400
        val old = prefs.all.filter { (k, v) -> k.startsWith("done.") && v is Long && v < limit }.keys
        if (old.isNotEmpty()) prefs.edit().apply { old.forEach { remove(it) } }.apply()
    }

    var registered: Set<String>
        get() = prefs.getStringSet("registered", emptySet()) ?: emptySet()
        set(value) { prefs.edit().putStringSet("registered", value.toSet()).apply() }

    var lastPro: Boolean
        get() = prefs.getBoolean("last_pro", false)
        set(value) { prefs.edit().putBoolean("last_pro", value).apply() }

    /** Wie `elyraBudget.syncFailureActive` der iOS-App. */
    var syncFailureActive: Boolean
        get() = prefs.getBoolean("sync_failure_active", false)
        set(value) { prefs.edit().putBoolean("sync_failure_active", value).apply() }
}
