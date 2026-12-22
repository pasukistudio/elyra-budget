package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppSettings
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.capture.CaptureInbox
import de.pasukistudio.elyrabudget.capture.CaptureRequest
import de.pasukistudio.elyrabudget.capture.MatchingBookings
import de.pasukistudio.elyrabudget.capture.PaymentPrefill
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.Tx
import java.io.File
import java.math.BigDecimal
import java.time.LocalDate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Zeigt, was von außen kommt, sobald nichts anderes im Weg ist: den ausgefüllten Editor für vorgemerkte Zahlungen und
 * geteilte Belege, den leeren für Verknüpfung und Kachel und „Bereich beitreten“ für einen Einladungslink. Ein offener
 * Editor bleibt stehen; was wartet, kommt danach.
 */
@Composable
fun CaptureHost(
    vm: AppViewModel, snapshot: Snapshot, selected: Household?, ready: Boolean, editorOpen: Boolean, settingsOpen: Boolean,
    onOpen: (Editor) -> Unit, onScan: () -> Unit, onSignIn: () -> Unit,
) {
    val context = LocalContext.current
    val inbox = remember { CaptureInbox.get(context) }
    val pending by inbox.pending.collectAsState()
    val request by inbox.request.collectAsState()
    val invitation by inbox.invitation.collectAsState()
    val reading by inbox.reading.collectAsState()
    val refused by inbox.refused.collectAsState()
    val session by vm.session.collectAsState()

    LaunchedEffect(ready, editorOpen, invitation, request, pending.firstOrNull()?.id, selected == null) {
        // Vor dem ersten Laden gibt es noch keinen Bereich, in den eine Buchung könnte.
        if (!ready || invitation != null || selected == null) return@LaunchedEffect
        val wanted = request
        if (wanted != null) {
            inbox.request.value = null
            if (!editorOpen) when (wanted) {
                CaptureRequest.EXPENSE -> onOpen(Editor.Transaction(null, selected.id))
                CaptureRequest.SCAN -> onScan()
            }
        } else if (!editorOpen) {
            pending.firstOrNull()?.let { onOpen(captureEditor(it, selected, snapshot, vm.settings)) }
        }
    }

    // Wer sich erst anmeldet, verlässt die Seite; danach steht sie mit dem Code wieder da.
    var signingIn by remember { mutableStateOf(false) }
    LaunchedEffect(settingsOpen, session, invitation) { if (!settingsOpen || session != null) signingIn = false }
    if (ready && !signingIn) invitation?.let { code ->
        JoinSheet(vm, linkCode = code, onSignIn = { signingIn = true; onSignIn() }) { inbox.invitation.value = null }
    }

    if (reading > 0 && pending.isEmpty() && ready) Box(Modifier.fillMaxSize().statusBarsPadding().padding(top = 8.dp), contentAlignment = Alignment.TopCenter) {
        Surface(shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainer, shadowElevation = 6.dp) {
            Row(Modifier.padding(horizontal = 18.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                Text(stringResource(R.string.capture_reading))
            }
        }
    }
    if (refused) AlertDialog(
        onDismissRequest = { inbox.refused.value = false },
        title = { Text(stringResource(R.string.capture_refused_title)) },
        text = { Text(stringResource(R.string.capture_refused_message)) },
        confirmButton = { TextButton(onClick = { inbox.refused.value = false }) { Text(stringResource(R.string.editors_ok)) } },
    )
}

/** Der Editor zu einer Zahlung oder einem Beleg: Bereich nach Währung, Budget wie beim letzten Mal bei diesem Händler. */
internal fun captureEditor(payment: PaymentPrefill, selected: Household, snapshot: Snapshot, settings: AppSettings?): Editor.Transaction {
    val area = payment.area(selected, snapshot.households) ?: selected
    val budget = payment.budget(area, snapshot) ?: settings?.lastUsedBudget(area.id, snapshot.budgets)
    return Editor.Transaction(
        null, area.id, budgetId = budget?.id, amount = payment.amountFor(area.currency), day = payment.date, payment = payment,
    )
}

/** Der Betrag einer Zahlung steht nur in einem Bereich ihrer Währung; was die Person selbst eingetippt hat, bleibt. */
internal fun amountAfterAreaChange(text: String, payment: PaymentPrefill, currency: String): String {
    val paid = payment.amount.value ?: return text
    return when {
        payment.fits(currency) -> text.ifBlank { amountText(paid) }
        parseAmount(text)?.compareTo(paid) == 0 -> ""
        else -> text
    }
}

/** Was eine Zahlung oder ein Beleg offen gelassen hat, und ob der Kauf schon gebucht ist. */
@Composable
internal fun PaymentSection(
    payment: PaymentPrefill, snapshot: Snapshot, vm: AppViewModel, household: String, amount: BigDecimal?, date: LocalDate,
    attached: Boolean, onDone: () -> Unit, onProblem: (String) -> Unit,
) {
    val pro by vm.isPro.collectAsState()
    val scope = rememberCoroutineScope()
    var elsewhere by remember { mutableStateOf<Tx?>(null) }
    var working by remember { mutableStateOf(false) }
    val currency = snapshot.household(household)?.currency ?: LocalCurrency.current
    fun attach(target: Tx) {
        val file = payment.receipt ?: return
        if (working) return
        working = true
        scope.launch {
            val done = withContext(Dispatchers.IO) { attachReceipt(vm, file, target) }
            working = false
            if (done) onDone() else onProblem(Texts.s(R.string.capture_attach_failed))
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        payment.amountNotice(currency)?.let { Notice(it) }
        if (!payment.dateRecognized) Notice(stringResource(R.string.capture_notice_receipt_date))
        if (payment.receipt != null) {
            if (!pro) Notice(stringResource(R.string.capture_notice_receipt_pro))
            val matches = if (amount == null || amount.signum() <= 0) emptyList() else MatchingBookings.find(amount, date, currency, snapshot).take(3)
            if (matches.isNotEmpty()) FormSection(stringResource(R.string.capture_matches_title)) {
                Column {
                    matches.forEachIndexed { index, match ->
                        if (index > 0) FormDivider()
                        Column(Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 12.dp)) {
                            Text("${match.title} · ${day(match.date)}")
                            Text(snapshot.householdName(match.householdId), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            if (match.hasReceipt) {
                                Text(stringResource(R.string.capture_matches_has_receipt), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            } else if (pro && attached) {
                                // Andere sehen den fremden Bereich womöglich mit, wie beim Verschieben einer Buchung.
                                TextButton(onClick = { if (match.householdId == household) attach(match) else elsewhere = match }, enabled = !working) {
                                    Text(stringResource(R.string.capture_matches_attach))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    elsewhere?.let { match ->
        AlertDialog(
            onDismissRequest = { elsewhere = null },
            title = { Text(stringResource(R.string.capture_attach_elsewhere_title)) },
            text = { Text(stringResource(R.string.capture_attach_elsewhere_message, snapshot.householdName(match.householdId))) },
            confirmButton = { TextButton(onClick = { elsewhere = null; attach(match) }) { Text(stringResource(R.string.capture_attach)) } },
            dismissButton = { TextButton(onClick = { elsewhere = null }) { Text(stringResource(R.string.editors_cancel)) } },
        )
    }
}

/** Hängt den geteilten Beleg an eine vorhandene Buchung, statt den Kauf ein zweites Mal zu buchen. */
private fun attachReceipt(vm: AppViewModel, file: File, target: Tx): Boolean {
    val data = runCatching { file.readBytes() }.getOrNull() ?: return false
    val path = vm.addReceipt(target.householdId, target.id, data) ?: return false
    if (!vm.repo.attachReceipt(target.id, path)) {
        vm.discardReceipt(path)
        return false
    }
    vm.keepReceipt(path)
    return true
}

@Composable
private fun Notice(text: String) {
    val tint = DesignColor.warn.readable()
    Row(Modifier.padding(horizontal = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons2.of("exclamationmark.triangle"), null, Modifier.size(18.dp), tint = tint)
        Text(text, style = MaterialTheme.typography.bodySmall, color = tint)
    }
}
