package de.pasukistudio.elyrabudget.capture

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.IntentCompat
import de.pasukistudio.elyrabudget.MainActivity
import de.pasukistudio.elyrabudget.sync.InvitationLink

/** Die Absichten, mit denen andere Teile des Systems die App öffnen. Keine davon speichert etwas. */
object CaptureIntents {
    /** Auch in `res/xml/shortcuts.xml`. */
    const val NEW_EXPENSE = "de.pasukistudio.elyrabudget.action.NEW_EXPENSE"
    const val SCAN_RECEIPT = "de.pasukistudio.elyrabudget.action.SCAN_RECEIPT"

    fun newExpense(context: Context): Intent =
        Intent(context, MainActivity::class.java).setAction(NEW_EXPENSE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    /** Nimmt an, was die App kennt; alles andere bleibt ohne Wirkung. */
    fun handle(context: Context, intent: Intent) {
        // Aus der Liste der letzten Apps kommt die alte Absicht noch einmal.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val inbox = CaptureInbox.get(context)
        when (intent.action) {
            NEW_EXPENSE -> inbox.request.value = CaptureRequest.EXPENSE
            SCAN_RECEIPT -> inbox.request.value = CaptureRequest.SCAN
            Intent.ACTION_SEND -> CaptureInbox.share(context, sharedFile(intent))
            Intent.ACTION_VIEW -> InvitationLink.code(intent.dataString.orEmpty())?.let { inbox.invitation.value = it }
        }
    }

    /** Fremde Zusätze können sich nicht lesen lassen; dann gilt die Datei als nicht zu gebrauchen. */
    private fun sharedFile(intent: Intent): Uri? =
        runCatching { IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java) }.getOrNull()
}
