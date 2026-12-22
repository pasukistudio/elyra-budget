package de.pasukistudio.elyrabudget.capture

import android.app.PendingIntent
import android.content.Context
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.notify.Channel
import de.pasukistudio.elyrabudget.notify.NotificationScheduler

/** Sagt, dass eine Zahlung vorgemerkt ist. Ein Tipp öffnet die App, die dann die ausgefüllte Buchung zeigt. */
object PaymentNotification {
    fun tag(id: String) = "payment-$id"

    fun title(entry: PaymentQueue.Entry): String {
        // Nur ein Betrag, den der Editor lesen kann; alles andere bleibt weg.
        val amount = entry.amount?.takeIf { PaymentAmount.parse(it).value != null }
        val merchant = entry.merchant
        return when {
            amount != null && merchant != null -> Texts.s(R.string.capture_noted_both, amount, merchant)
            amount != null -> Texts.s(R.string.capture_noted_amount, amount)
            merchant != null -> Texts.s(R.string.capture_noted_merchant, merchant)
            else -> Texts.s(R.string.capture_noted)
        }
    }

    /** Ohne Erlaubnis erscheint nichts; vorgemerkt ist die Zahlung trotzdem. */
    fun post(context: Context, entry: PaymentQueue.Entry) {
        val app = context.applicationContext
        if (!NotificationScheduler.canPost(app)) return
        NotificationScheduler.ensureChannels(app)
        val open = app.packageManager.getLaunchIntentForPackage(app.packageName)?.let {
            PendingIntent.getActivity(app, 0, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val body = Texts.s(R.string.capture_noted_body)
        val notification = NotificationCompat.Builder(app, Channel.BOOKINGS.id)
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setContentTitle(title(entry))
            .setContentText(body)
            .setContentIntent(open)
            .setAutoCancel(true)
            // Betrag und Händler gehören nicht auf den Sperrbildschirm: Dort erscheint gar nichts.
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .build()
        try {
            NotificationManagerCompat.from(app).notify(tag(entry.id), 0, notification)
        } catch (_: SecurityException) {
        }
    }
}
