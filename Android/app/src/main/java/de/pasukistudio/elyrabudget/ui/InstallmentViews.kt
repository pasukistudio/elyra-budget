package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.InstallmentForm
import de.pasukistudio.elyrabudget.data.InstallmentSchedule
import de.pasukistudio.elyrabudget.data.InstallmentText
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.parseTypedAmount
import java.time.LocalDate

/** Was in ein Betragsfeld der Ratenzahlung darf; was es bedeutet, sagt `parseTypedAmount`. */
private fun isTypedAmount(text: String) = text.length <= 15 && text.all { it.isDigit() || it == '.' || it == ',' || it == ' ' }

/** Beschriftung links, Eingabe rechts. */
@Composable
private fun InputRow(label: String, value: String, placeholder: String, keyboard: KeyboardType, onChange: (String) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f).padding(start = 17.dp))
        Box(Modifier.width(130.dp)) { FormTextField(value, onChange, placeholder, keyboardType = keyboard) }
    }
}

@Composable
private fun ValueRow(label: String, value: String) {
    FormRow(label) { Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant) }
}

/** Rate oder Anzahl und was vorher bezahlt wurde, wie `InstallmentEditorSection` in iOS. */
@Composable
fun InstallmentSection(
    form: InstallmentForm,
    rateText: String,
    countText: String,
    paidText: String,
    offersCount: Boolean,
    preview: String?,
    notice: String?,
    /** Bei einem bestehenden Plan: wo er mit dem Eingegebenen steht. */
    state: InstallmentSchedule?,
    onMode: (InstallmentForm.Mode) -> Unit,
    onRate: (String) -> Unit,
    onCount: (String) -> Unit,
    onPaid: (String) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        FormSection("Ratenplan") {
            if (offersCount) {
                Segmented(InstallmentForm.Mode.entries.map { it to it.title }, form.mode, onMode, Modifier.padding(horizontal = 13.dp, vertical = 12.dp))
                FormDivider()
            }
            if (form.mode == InstallmentForm.Mode.RATE) {
                InputRow("Rate", rateText, "Eingeben", KeyboardType.Decimal) { if (isTypedAmount(it)) onRate(it) }
            } else {
                InputRow("Anzahl Raten", countText, "Eingeben", KeyboardType.Number) { if (it.length <= 4 && it.all(Char::isDigit)) onCount(it) }
                form.rate?.let { FormDivider(); ValueRow("Rate", money(it)) }
            }
            FormDivider()
            // Bei einem bestehenden Plan stehen die Buchungen darunter.
            InputRow(if (state == null) "Schon bezahlt" else "Vorher bezahlt", paidText, "0 Raten", KeyboardType.Number) {
                if (it.length <= 4 && it.all(Char::isDigit)) onPaid(it)
            }
            if (state != null) {
                FormDivider()
                ValueRow("Seitdem gebucht", "${InstallmentText.rates(state.bookedCount)}, ${money(state.bookedAmount)}")
                if (state.specialAmount.signum() > 0) { FormDivider(); ValueRow("Sonderzahlungen", money(state.specialAmount)) }
                FormDivider()
                ValueRow("Noch offen", money(state.open))
            }
        }
        val footer = Modifier.padding(horizontal = 17.dp)
        val style = MaterialTheme.typography.bodySmall
        if (form.problem != null) {
            Text(form.problem!!, footer, style = style, color = Ios.red())
        } else {
            preview?.let { Text(it, footer, style = style, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            notice?.let { Text(it, footer, style = style, fontWeight = FontWeight.SemiBold) }
        }
    }
}

/** Fortschritt und Zahlen einer Ratenzahlung im Verlauf. */
@Composable
fun InstallmentSummary(cost: FixedCost, plan: InstallmentSchedule, onSpecialPayment: () -> Unit) {
    @Composable
    fun line(label: String, value: String) {
        Row(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
            Text(label, Modifier.weight(1f))
            Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    Column(Modifier.fillMaxWidth().padding(bottom = 12.dp)) {
        Bar(InstallmentText.progress(plan), MaterialTheme.colorScheme.primary, height = 4.dp)
        line("Bezahlte Raten", InstallmentText.count(plan))
        if (cost.paidBeforeCount > 0) line("Davon vorher bezahlt", InstallmentText.rates(cost.paidBeforeCount))
        line("Noch offen", money(plan.open))
        line("Gesamtbetrag", money(plan.total))
        plan.endDate?.let { line("Letzte Rate", day(it)) }
        if (plan.overpaid.signum() > 0) line("Zu viel gezahlt", money(plan.overpaid))
        if (!plan.isPaidOff) androidx.compose.material3.TextButton(onClick = onSpecialPayment) { Text("Sonderzahlung") }
    }
}

/** Eine Zahlung außer der Reihe: Die Rate bleibt, die Laufzeit wird kürzer. */
@Composable
fun SpecialPaymentEditor(cost: FixedCost, snapshot: Snapshot, repo: Repository, onClose: () -> Unit) {
    var text by remember { mutableStateOf("") }
    var date by remember { mutableStateOf(LocalDate.now()) }
    val amount = parseTypedAmount(text)
    val plan = InstallmentSchedule.of(cost, snapshot.transactions) ?: return
    val valid = amount != null && amount.signum() > 0 && amount <= plan.open
    val hint = when {
        text.isNotBlank() && amount == null -> "Bitte einen Betrag mit höchstens zwei Nachkommastellen eingeben."
        amount == null || amount.signum() <= 0 -> "Noch offen: ${money(plan.open)}"
        amount > plan.open -> "Höchstens ${money(plan.open)}, mehr ist nicht offen."
        amount.compareTo(plan.open) == 0 -> "Damit ist alles bezahlt."
        else -> InstallmentSchedule.of(cost, snapshot.transactions, amount)?.endDate?.let { "Neue letzte Rate: ${day(it)}" }
    }
    var saved by remember { mutableStateOf(false) }
    EditorPage(
        title = "Sonderzahlung",
        onClose = onClose,
        saveEnabled = valid && !saved,
        saveTitle = "Buchen",
        onSave = {
            saved = true
            // Der Stand kann sich seit dem Öffnen geändert haben; dann bleibt die Seite offen.
            if (runCatching { repo.addSpecialPayment(cost.id, amount!!, date) }.isSuccess) onClose() else saved = false
        },
    ) {
        FormSection(null, footer = hint) { BigAmount(text, autoFocus = true, keepSeparators = true) { if (isTypedAmount(it)) text = it } }
        FormSection(null) { FormRow("Datum") { DatePill(date, latest = LocalDate.now()) { date = it } } }
    }
}
