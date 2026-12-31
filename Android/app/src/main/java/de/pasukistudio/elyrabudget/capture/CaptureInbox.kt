package de.pasukistudio.elyrabudget.capture

import android.content.Context
import android.net.Uri
import androidx.core.app.NotificationManagerCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.File

/** Was von außen gewünscht ist und keine Daten mitbringt: über Verknüpfung oder Kachel. */
enum class CaptureRequest { EXPENSE, SCAN }

/**
 * Alles, was von außen kommt, bis die App es zeigen kann: vorgemerkte Zahlungen, geteilte Belege, Einladungslinks und
 * der Wunsch nach einem leeren Editor. Zahlungen und Belege liegen in Dateien, bis ihr Editor geschlossen ist.
 */
class CaptureInbox(
    private val queue: PaymentQueue,
    private val receipts: ReceiptInbox,
    private val read: suspend (File) -> ReceiptFacts,
    private val closed: (String) -> Unit = {},
) {
    private val _pending = MutableStateFlow<List<PaymentPrefill>>(emptyList())

    /** Wartet auf die Person, älteste zuerst; das erste steht im Editor, bis [finish] es erledigt. */
    val pending: StateFlow<List<PaymentPrefill>> = _pending

    /** Geteilte Belege, die gerade gelesen werden. */
    val reading = MutableStateFlow(0)

    /** Eine geteilte Datei war kein Bild und kein PDF, oder sie war zu groß. */
    val refused = MutableStateFlow(false)
    val request = MutableStateFlow<CaptureRequest?>(null)

    /** Der Code eines geöffneten Einladungslinks. Nur im Speicher. */
    val invitation = MutableStateFlow<String?>(null)

    /** Die App ist zu sehen; dann öffnet sich der Editor sofort und eine Mitteilung wäre zu viel. */
    @Volatile var visible = false

    val isBusy: Boolean get() = _pending.value.isNotEmpty() || reading.value > 0 || request.value != null || invitation.value != null

    private val lock = Mutex()
    /** In diesem Lauf der App schon gelesen oder erledigt. */
    private val taken = mutableSetOf<String>()

    private fun show(prefill: PaymentPrefill) = synchronized(taken) {
        if (taken.add(prefill.id)) _pending.update { it + prefill }
    }

    /** Merkt eine Zahlung vor. Falsch für eine Wiederholung oder wenn zu viele warten. */
    fun record(entry: PaymentQueue.Entry): Boolean = queue.append(entry).also { if (it) show(PaymentPrefill.of(entry)) }

    /** Holt, was in Dateien wartet, auch aus einem früheren Lauf der App. */
    suspend fun load() = lock.withLock {
        runCatching { queue.entries() }.onFailure { android.util.Log.e("Erfassen", "Vorgemerkte Zahlungen nicht lesbar", it) }
            .getOrDefault(emptyList()).forEach { show(PaymentPrefill.of(it)) }
        for (file in receipts.files()) {
            if (synchronized(taken) { file.path in taken }) continue
            reading.update { it + 1 }
            try {
                show(PaymentPrefill.of(file, read(file)))
            } finally {
                reading.update { it - 1 }
            }
        }
    }

    /** Nimmt eine geteilte Datei an; null heißt, sie war nicht zu gebrauchen. */
    suspend fun share(data: ByteArray?) {
        val stored = data != null && runCatching { receipts.add(data) }.onFailure { android.util.Log.w("Erfassen", "Beleg nicht abgelegt", it) }.isSuccess
        if (stored) load() else refused.value = true
    }

    /** Der Editor ist zu, gespeichert oder nicht. */
    fun finish(prefill: PaymentPrefill) {
        _pending.update { list -> list.filter { it.id != prefill.id } }
        if (prefill.receipt != null) receipts.remove(prefill.receipt)
        else runCatching { queue.remove(prefill.id) }.onFailure { android.util.Log.e("Erfassen", "Vorgemerkte Zahlung nicht entfernt", it) }
        closed(prefill.id)
    }

    companion object {
        @Volatile private var shared: CaptureInbox? = null
        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        /** Ein Eingang je Prozess: Der Empfänger läuft auch ohne Oberfläche. */
        fun get(context: Context): CaptureInbox = shared ?: synchronized(this) {
            shared ?: context.applicationContext.let { app ->
                CaptureInbox(
                    PaymentQueue(File(app.filesDir, "payment-queue.json")),
                    ReceiptInbox(File(app.filesDir, "receipt-inbox")),
                    ReceiptRecognizer::facts,
                    closed = { NotificationManagerCompat.from(app).cancel(PaymentNotification.tag(it), 0) },
                ).also { shared = it }
            }
        }

        /** Kopiert die geteilte Datei gleich: Das Leserecht gilt nur, solange die Ansicht lebt, die es bekam. */
        fun share(context: Context, uri: Uri?) {
            val app = context.applicationContext
            val inbox = get(app)
            inbox.reading.update { it + 1 }
            scope.launch {
                try {
                    inbox.share(uri?.let { ReceiptInbox.read(context, it) })
                } finally {
                    inbox.reading.update { it - 1 }
                }
            }
        }

        fun load(context: Context) {
            val inbox = get(context)
            scope.launch { inbox.load() }
        }
    }
}
