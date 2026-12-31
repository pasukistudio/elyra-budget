package de.pasukistudio.elyrabudget.capture

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import de.pasukistudio.elyrabudget.Texts

/**
 * Der Eingang für Automations-Apps wie Tasker oder MacroDroid, das Gegenstück zum Kurzbefehl auf iOS. Jede App auf dem
 * Gerät kann ihn aufrufen. Er merkt deshalb nur vor, speichert nie eine Buchung, prüft alles ([PaymentInput]) und
 * antwortet nicht, und er ist aus, bis die Person ihn einschaltet.
 */
class PaymentReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION || !CapturePrefs(context).automation) return
        // Schon das Auspacken fremder Zusätze kann scheitern.
        val entry = runCatching {
            @Suppress("DEPRECATION")
            PaymentInput.entry(FIELDS.associateWith { intent.extras?.get(it) })
        }.getOrNull() ?: return
        Texts.install(context)
        try {
            val inbox = CaptureInbox.get(context)
            if (inbox.record(entry) && !inbox.visible) PaymentNotification.post(context, entry)
        } catch (error: java.io.IOException) {
            android.util.Log.e("Erfassen", "Zahlung nicht vorgemerkt", error)
        }
    }

    companion object {
        /** Auch im Manifest und auf der Seite „Schnell erfassen“. */
        const val ACTION = "de.pasukistudio.elyrabudget.action.NOTE_PAYMENT"
        val FIELDS = listOf(PaymentInput.AMOUNT, PaymentInput.MERCHANT, PaymentInput.CARD, PaymentInput.DATE)
    }
}

/** Bleibt auf dem Gerät. */
class CapturePrefs(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("capture", Context.MODE_PRIVATE)

    /** Ob andere Apps Zahlungen vormerken dürfen. */
    var automation: Boolean
        get() = prefs.getBoolean("automation", false)
        set(value) { prefs.edit().putBoolean("automation", value).apply() }
}
