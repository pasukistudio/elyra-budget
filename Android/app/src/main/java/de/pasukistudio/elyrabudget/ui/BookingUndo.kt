package de.pasukistudio.elyrabudget.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.dismiss
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.DeletedTransaction
import de.pasukistudio.elyrabudget.data.Repository
import java.time.LocalDate
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/**
 * Was eben von Hand gebucht oder gelöscht wurde, einen Moment lang zum Zurücknehmen angeboten (iOS `BookingUndo`).
 * Es gilt für alle Tabs, damit die Leiste beim Wechseln bleibt.
 */
class BookingUndo(
    private val scope: CoroutineScope,
    private val duration: Long = DURATION,
    /** Mit Vorlesefunktion lässt sich nicht sagen, wie lange der Weg zur Leiste dauert. */
    private val staysOpen: () -> Boolean = { false },
) {
    class Offer(val message: String, val bookings: List<String> = emptyList(), val deleted: DeletedTransaction? = null)

    /** Eine von Hand gebuchte Fixkoste. */
    data class Booked(val id: String, val title: String, val date: LocalDate)

    private val current = MutableStateFlow<Offer?>(null)
    val offer: StateFlow<Offer?> = current
    private var expiry: Job? = null

    fun offer(booked: List<Booked>) {
        val first = booked.firstOrNull() ?: return
        val message = if (booked.size == 1) {
            Texts.s(R.string.sheets_undo_booked, first.title, Texts.formatter(R.string.shell_fmt_day_month_short).format(first.date))
        } else Texts.n(R.plurals.sheets_undo_booked_many, booked.size)
        show(Offer(message, bookings = booked.map { it.id }))
    }

    fun offer(deleted: DeletedTransaction?) {
        if (deleted?.canBeUndone != true) return
        show(Offer(Texts.s(R.string.sheets_undo_deleted, deleted.title), deleted = deleted))
    }

    /** Ersetzt ein früheres Angebot. */
    private fun show(offer: Offer) {
        expiry?.cancel()
        current.value = offer
        if (staysOpen()) return
        expiry = scope.launch {
            delay(duration)
            if (current.value === offer) current.value = null
        }
    }

    fun dismiss() {
        expiry?.cancel()
        current.value = null
    }

    /** Nimmt das Angebot an; false, wenn es nicht mehr geht. */
    fun undo(repo: Repository): Boolean {
        val offer = current.value ?: return true
        dismiss()
        return runCatching {
            if (offer.deleted != null) repo.restoreTransaction(offer.deleted) else repo.undoBookings(offer.bookings) > 0
        }.getOrDefault(false)
    }

    companion object {
        const val DURATION = 8_000L
    }
}

/** Die Leiste über den Tabs. */
@Composable
fun BookingUndoBar(undo: BookingUndo, repo: Repository, modifier: Modifier = Modifier) {
    val offer by undo.offer.collectAsState()
    var failed by remember { mutableStateOf(false) }
    val view = LocalView.current
    LaunchedEffect(offer) {
        @Suppress("DEPRECATION")
        offer?.let { view.announceForAccessibility(it.message) }
    }
    AnimatedContent(
        offer, modifier.fillMaxWidth(), contentAlignment = Alignment.BottomCenter, label = "undo",
        transitionSpec = {
            (slideInVertically(tween(300)) { it } + fadeIn(tween(300))) togetherWith (slideOutVertically(tween(300)) { it } + fadeOut(tween(300))) using null
        },
    ) { shown ->
        if (shown == null) Box(Modifier.fillMaxWidth())
        else Surface(
            Modifier.padding(horizontal = 16.dp, vertical = 8.dp).designContentWidth().semantics { dismiss { undo.dismiss(); true } },
            shape = RoundedCornerShape(24.dp), color = MaterialTheme.colorScheme.surfaceContainer, shadowElevation = 8.dp,
        ) {
            AdaptiveStack(Modifier.padding(start = 18.dp, end = 8.dp, top = 6.dp, bottom = 6.dp), spacing = 10.dp) {
                Row(Modifier.fill(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons2.of("checkmark.circle.fill"), null, Modifier.size(20.dp))
                    Text(shown.message, style = DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold))
                }
                TextButton(onClick = { if (!undo.undo(repo)) failed = true }, Modifier.heightIn(min = 48.dp)) {
                    Text(
                        stringResource(R.string.sheets_undo), style = DesignType.subheadline.copy(fontWeight = FontWeight.Bold),
                        color = MaterialTheme.colorScheme.primary.readable(),
                    )
                }
            }
        }
    }
    if (failed) AlertDialog(
        onDismissRequest = { failed = false }, title = { Text(stringResource(R.string.editors_not_possible)) },
        text = { Text(stringResource(R.string.sheets_undo_failed)) },
        confirmButton = { TextButton(onClick = { failed = false }) { Text(stringResource(R.string.editors_ok)) } },
    )
}
