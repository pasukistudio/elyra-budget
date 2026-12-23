package de.pasukistudio.elyrabudget.notify

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import de.pasukistudio.elyrabudget.AppSettings
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.LocalStore
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * Die dünne Schicht zu Android: Kanäle, AlarmManager und das Zeigen der Meldungen.
 * Was erscheinen soll, entscheidet `NotificationPlanner`.
 */
object NotificationScheduler {
    private const val ACTION = "de.pasukistudio.elyrabudget.NOTIFY"

    /** Gelingt das Planen nicht, steht es im Protokoll; der nächste Anlass plant neu. */
    internal fun report(error: Throwable) {
        android.util.Log.e("Erinnerungen", "Erinnerungen nicht neu geplant", error)
    }

    private val foregroundTick = MutableStateFlow(0)

    /** Beim Zurückkehren in die App aufrufen, damit Tageswechsel erkannt werden. */
    fun onForeground() = foregroundTick.update { it + 1 }

    /**
     * Plant bei jeder Änderung von Daten, Schaltern oder Pro-Stand und beim Zurückkehren in die App neu.
     * Einmal beim Start des ViewModels aufrufen.
     */
    @OptIn(FlowPreview::class)
    fun observe(context: Context, scope: CoroutineScope, snapshot: Flow<Snapshot>, isPro: Flow<Boolean>, settings: AppSettings) {
        val app = context.applicationContext
        combine(snapshot, isPro, settings.notifications.values, settings.values, foregroundTick) { s, pro, config, values, _ ->
            Triple(s, pro, config.copy(currency = values.currency))
        }
            .debounce(1_000)
            .onEach { (s, pro, config) ->
                // Der erste Stand ist leer, bevor der Speicher gelesen wurde.
                if (s.households.isNotEmpty()) {
                    withContext(Dispatchers.IO) { runCatching { reschedule(app, s, config, pro) }.onFailure(::report) }
                }
            }
            .launchIn(scope)
    }

    fun reschedule(context: Context, snapshot: Snapshot, settings: AppSettings, isPro: Boolean) =
        reschedule(context, snapshot, settings.notifications.values.value.copy(currency = settings.values.value.currency), isPro)

    fun reschedule(
        context: Context, snapshot: Snapshot, config: NotifyConfig, isPro: Boolean,
        now: LocalDateTime = LocalDateTime.now(),
    ) {
        val app = context.applicationContext
        Texts.install(app)
        val state = NotifyState(app)
        state.lastPro = isPro
        for (id in state.registered) cancelAlarm(app, id)
        state.registered = emptySet()
        state.prune(now.toLocalDate())
        if (!canPost(app)) return
        ensureChannels(app)

        val scheduled = mutableSetOf<String>()
        for (item in NotificationPlanner.plan(snapshot, config, isPro, now, state::isDone)) {
            if (!item.at.isAfter(now)) {
                show(app, item)
            } else {
                setAlarm(app, item)
                scheduled += item.id
            }
        }
        state.registered = scheduled
    }

    // MARK: - Kanäle und Zeigen

    fun ensureChannels(context: Context) {
        Texts.install(context)
        val manager = context.getSystemService(NotificationManager::class.java)
        for (channel in Channel.entries) {
            // Gleiche Kennung: Name und Beschreibung folgen so auch nach einem Sprachwechsel.
            manager.createNotificationChannel(
                NotificationChannel(channel.id, channel.title, NotificationManager.IMPORTANCE_DEFAULT)
                    .apply { description = channel.description },
            )
        }
    }

    fun canPost(context: Context) = NotificationManagerCompat.from(context).areNotificationsEnabled()

    /** Zeigt die Meldung jetzt und merkt sich, dass sie gezeigt wurde. */
    fun show(context: Context, item: PlannedNotification) {
        if (!canPost(context)) return
        val app = context.applicationContext
        val state = NotifyState(app)
        if (item.onceKey != null && state.isDone(item.onceKey)) return
        ensureChannels(app)
        val open = app.packageManager.getLaunchIntentForPackage(app.packageName)?.let {
            PendingIntent.getActivity(app, 0, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val notification = NotificationCompat.Builder(app, item.channel.id)
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setContentTitle(item.title)
            .setContentText(item.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(item.body))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        try {
            NotificationManagerCompat.from(app).notify(item.id, 0, notification)
        } catch (_: SecurityException) {
            return
        }
        item.allKeys.forEach { state.markDone(it) }
    }

    /** Zeigt jetzt oder legt sie auf das Ende der Ruhezeit; für einzelne Ereignisse wie Abgleichfehler. */
    fun deliver(context: Context, item: PlannedNotification, now: LocalDateTime = LocalDateTime.now()) {
        val app = context.applicationContext
        if (!canPost(app)) return
        if (item.onceKey != null && NotifyState(app).isDone(item.onceKey)) return
        if (!item.at.isAfter(now)) show(app, item) else setAlarm(app, item)
    }

    // MARK: - Alarme

    private fun pendingIntent(context: Context, id: String, item: PlannedNotification?, flags: Int): PendingIntent? {
        val intent = Intent(context, NotificationReceiver::class.java)
            .setAction(ACTION)
            .setData(Uri.parse("elyra-notify://" + Uri.encode(id)))
        if (item != null) {
            intent.putExtra("id", item.id).putExtra("channel", item.channel.name).putExtra("title", item.title)
                .putExtra("body", item.body).putExtra("once", item.onceKey).putExtra("repeats", item.repeatsMonthly)
                .putExtra("covered", item.coveredKeys.toTypedArray())
        }
        return PendingIntent.getBroadcast(context, 0, intent, flags or PendingIntent.FLAG_IMMUTABLE)
    }

    fun setAlarm(context: Context, item: PlannedNotification) {
        val manager = context.getSystemService(AlarmManager::class.java)
        val pending = pendingIntent(context, item.id, item, PendingIntent.FLAG_UPDATE_CURRENT) ?: return
        val millis = item.at.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, millis, pending)
    }

    fun cancelAlarm(context: Context, id: String) {
        val pending = pendingIntent(context, id, null, PendingIntent.FLAG_NO_CREATE) ?: return
        context.getSystemService(AlarmManager::class.java).cancel(pending)
        pending.cancel()
    }

    internal fun handleAlarm(context: Context, intent: Intent) {
        val channel = Channel.entries.firstOrNull { it.name == intent.getStringExtra("channel") } ?: return
        val item = PlannedNotification(
            id = intent.getStringExtra("id") ?: return,
            channel = channel,
            title = intent.getStringExtra("title").orEmpty(),
            body = intent.getStringExtra("body").orEmpty(),
            at = LocalDateTime.now(),
            onceKey = intent.getStringExtra("once"),
            repeatsMonthly = intent.getBooleanExtra("repeats", false),
            coveredKeys = intent.getStringArrayExtra("covered")?.toList().orEmpty(),
        )
        show(context, item)
        val config = NotificationPrefs(context).values.value
        if (item.repeatsMonthly && config.budget) {
            setAlarm(context, item.copy(at = NotificationPlanner.nextMonthReminder(LocalDateTime.now(), config)))
        }
    }
}

/** Nimmt die Alarme entgegen und zeigt die Meldung. */
class NotificationReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        Texts.install(context)
        NotificationScheduler.handleAlarm(context, intent)
    }
}

/** Nach dem Neustart und nach einem Update sind die Alarme weg; alles wird neu geplant. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        Texts.install(context)
        val pending = goAsync()
        Thread {
            try {
                val app = context.applicationContext
                val snapshot = Repository(LocalStore(app)).snapshot()
                NotificationScheduler.reschedule(app, snapshot, AppSettings(app), NotifyState(app).lastPro)
            } catch (error: Exception) {
                NotificationScheduler.report(error)
            } finally {
                pending.finish()
            }
        }.start()
    }
}

/**
 * Einzelne Ereignisse der App: fehlgeschlagene automatische Buchung und Abgleichfehler.
 * `attach` einmal mit dem Anwendungskontext aufrufen (macht das ViewModel); sonst den Kontext mitgeben.
 */
object Notifier {
    private var attached: Context? = null

    fun attach(context: Context) {
        attached = context.applicationContext
    }

    private fun resolve(context: Context?): Context? = (context ?: attached)?.applicationContext?.also { Texts.install(it) }

    private fun config(context: Context) = NotificationPrefs(context).values.value

    /** Höchstens einmal am Tag. */
    fun automaticBookingFailed(
        message: String? = null,
        context: Context? = null,
    ) {
        val app = resolve(context) ?: return
        val config = config(app)
        if (!config.bookingFailure) return
        val now = LocalDateTime.now()
        val day = NotificationPlanner.dayKey(now.toLocalDate())
        NotificationScheduler.deliver(
            app,
            NotificationPlanner.immediate(
                "automatic-booking-failure-$day", Channel.BOOKINGS, Texts.s(R.string.system_notify_booking_failed_title),
                message ?: Texts.s(R.string.system_notify_booking_failed_body),
                config, now, "booking-failure.$day",
            ),
            now,
        )
    }

    /** Abgleich fehlgeschlagen. Merkt sich den Fehler, damit `syncRecovered` weiß, dass er behoben wurde. */
    fun syncFailed(message: String? = null, context: Context? = null) {
        val app = resolve(context) ?: return
        NotifyState(app).syncFailureActive = true
        val config = config(app)
        if (!config.syncError) return
        val now = LocalDateTime.now()
        val day = NotificationPlanner.dayKey(now.toLocalDate())
        NotificationScheduler.deliver(
            app,
            NotificationPlanner.immediate(
                "sync-error-$day", Channel.SYNC, Texts.s(R.string.system_notify_sync_failed_title),
                message ?: Texts.s(R.string.system_notify_sync_failed_body), config, now, "sync-error.$day",
            ),
            now,
        )
    }

    /** Nur nach einem gemeldeten Fehler; zeigt "Abgleich wieder aktiv", wenn der Schalter an ist. */
    fun syncRecovered(context: Context? = null) {
        val app = resolve(context) ?: return
        val state = NotifyState(app)
        if (!state.syncFailureActive) return
        state.syncFailureActive = false
        val now = LocalDateTime.now()
        val day = NotificationPlanner.dayKey(now.toLocalDate())
        // Ein noch wartender oder gezeigter Fehler ist erledigt; ein neuer Fehler darf wieder melden.
        NotificationScheduler.cancelAlarm(app, "sync-error-$day")
        NotificationManagerCompat.from(app).cancel("sync-error-$day", 0)
        state.clearDone("sync-error.$day")
        val config = config(app)
        if (!config.syncRecovery) return
        NotificationScheduler.deliver(
            app,
            NotificationPlanner.immediate(
                "sync-recovered-$day", Channel.SYNC, Texts.s(R.string.system_notify_sync_recovered_title),
                Texts.s(R.string.system_notify_sync_recovered_body), config, now,
            ),
            now,
        )
    }
}
