package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.FixedCostFigures
import de.pasukistudio.elyrabudget.data.InstallmentForm
import de.pasukistudio.elyrabudget.data.InstallmentSchedule
import de.pasukistudio.elyrabudget.data.InstallmentText
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.parseTypedAmount
import java.time.LocalDate

/** Beschriftung links, Eingabe rechts. */
@Composable
private fun InputRow(label: String, value: String, placeholder: String, keyboard: KeyboardType, onChange: (String) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f).padding(start = 16.dp).clearAndSetSemantics {}, style = DesignType.body)
        Box(Modifier.width(130.dp)) { FormTextField(value, onChange, placeholder, keyboardType = keyboard, label = label, atEnd = true) }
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
        FormSection(stringResource(R.string.editors_installment_plan)) {
            if (offersCount) {
                Segmented(InstallmentForm.Mode.entries.map { it to it.title }, form.mode, onMode, Modifier.padding(horizontal = 13.dp, vertical = 12.dp))
                FormDivider()
            }
            if (form.mode == InstallmentForm.Mode.RATE) {
                AmountFormRow(stringResource(R.string.editors_mode_rate), rateText, onRate, keepSeparators = true)
            } else {
                InputRow(stringResource(R.string.editors_installment_count), countText, stringResource(R.string.editors_enter), KeyboardType.Number) { if (it.length <= 4 && it.all(Char::isDigit)) onCount(it) }
                form.rate?.let { FormDivider(); ValueRow(stringResource(R.string.editors_mode_rate), areaMoney(it)) }
            }
            FormDivider()
            // Bei einem bestehenden Plan stehen die Buchungen darunter.
            InputRow(stringResource(if (state == null) R.string.editors_already_paid else R.string.editors_paid_before), paidText, stringResource(R.string.editors_zero_installments), KeyboardType.Number) {
                if (it.length <= 4 && it.all(Char::isDigit)) onPaid(it)
            }
            if (state != null) {
                FormDivider()
                ValueRow(stringResource(R.string.editors_booked_since), "${InstallmentText.rates(state.bookedCount)}, ${areaMoney(state.bookedAmount)}")
                if (state.specialAmount.signum() > 0) { FormDivider(); ValueRow(stringResource(R.string.editors_special_payments), areaMoney(state.specialAmount)) }
                FormDivider()
                ValueRow(stringResource(R.string.editors_remaining), areaMoney(state.open))
            }
        }
        val footer = Modifier.padding(horizontal = 16.dp)
        val style = DesignType.footnote
        if (form.problem != null) {
            Text(form.problem!!, footer, style = style, color = Ios.red())
        } else {
            preview?.let { Text(it, footer, style = style, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            notice?.let { Text(it, footer, style = style, fontWeight = FontWeight.SemiBold) }
        }
    }
}

/** Eine laufende Ratenzahlung: Die Karte öffnet den Plan, der Knopf bucht eine Sonderzahlung. */
@Composable
fun InstallmentCard(cost: FixedCost, symbol: String, figures: FixedCostFigures, today: LocalDate, onSpecialPayment: () -> Unit) {
    val plan = figures.schedule(cost) ?: return
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        MoneyRow(
            symbol, DesignColor.fixedCost, cost.title, installmentSubtitle(plan, figures.nextDate(cost), today), money(figures.amount(cost)),
            note = stringResource(R.string.plan_per_installment),
        )
        ProgressBar(InstallmentText.progress(plan), DesignColor.fixedCost)
        AdaptiveStack(spacing = 8.dp) {
            Text(
                InstallmentText.status(plan, ::money), Modifier.fill(), style = DesignType.caption.mono,
                color = if (plan.overpaid.signum() > 0) DesignColor.over.readable() else MaterialTheme.colorScheme.onSurfaceVariant,
            )
            CapsuleButton(
                stringResource(R.string.editors_special_payment), onSpecialPayment, label = stringResource(R.string.plan_special_payment_for, cost.title),
            )
        }
    }
}

/** „3 von 12 Raten · am 1. Dez. · überfällig“. */
internal fun installmentSubtitle(plan: InstallmentSchedule, next: LocalDate?, today: LocalDate): String {
    if (next == null) return InstallmentText.count(plan)
    val date = dueDateText(next, today)
    val text = plan.totalCount?.let { Texts.s(R.string.plan_installments_next, plan.paidCount, it, date) } ?: "${InstallmentText.count(plan)} · $date"
    return if (next < today) Texts.s(R.string.editors_overdue_line, text) else text
}

/** Fortschritt und Zahlen einer Ratenzahlung im Verlauf. */
@Composable
fun InstallmentSummary(cost: FixedCost, plan: InstallmentSchedule, onSpecialPayment: () -> Unit, modifier: Modifier = Modifier) {
    val paid = "${stringResource(R.string.plan_paid)}: ${percentOf(plan.paid.toDouble(), plan.total.toDouble()).coerceIn(0, 100)} %"
    FormCard(modifier) {
        ProgressBar(
            InstallmentText.progress(plan), DesignColor.fixedCost,
            Modifier.padding(horizontal = 17.dp, vertical = 18.dp).semantics { contentDescription = paid },
        )
        val lines = listOfNotNull(
            stringResource(R.string.editors_paid_installments) to InstallmentText.count(plan),
            if (cost.paidBeforeCount > 0) stringResource(R.string.editors_of_which_before) to InstallmentText.rates(cost.paidBeforeCount) else null,
            stringResource(R.string.editors_remaining) to money(plan.open),
            stringResource(R.string.editors_total_amount) to money(plan.total),
            plan.endDate?.let { stringResource(R.string.editors_last_installment) to day(it) },
            if (plan.overpaid.signum() > 0) stringResource(R.string.editors_overpaid) to money(plan.overpaid) else null,
        )
        for ((label, value) in lines) { FormDivider(); ValueRow(label, value) }
        if (!plan.isPaidOff) {
            FormDivider()
            TextButton(onClick = onSpecialPayment, Modifier.fillMaxWidth().heightIn(min = 56.dp)) {
                Icon(Icons2.of("plus.circle"), null, Modifier.size(20.dp))
                Text(stringResource(R.string.editors_special_payment), Modifier.padding(start = 8.dp), style = DesignType.body)
            }
        }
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
        text.isNotBlank() && amount == null -> stringResource(R.string.editors_special_invalid)
        amount == null || amount.signum() <= 0 -> stringResource(R.string.editors_special_open, areaMoneyOf(snapshot, cost, plan.open))
        amount > plan.open -> stringResource(R.string.editors_special_max, areaMoneyOf(snapshot, cost, plan.open))
        amount.compareTo(plan.open) == 0 -> stringResource(R.string.editors_special_all)
        else -> InstallmentSchedule.of(cost, snapshot.transactions, amount)?.endDate?.let { stringResource(R.string.editors_special_new_last, day(it)) }
    }
    var saved by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    EditorPage(
        title = stringResource(R.string.editors_special_payment),
        currency = snapshot.household(cost.householdId)?.currency,
        problem = problem, onProblemDismissed = { problem = null },
        values = EditorValues(EditorValues.amount(text, amount), date),
        onClose = onClose,
        saveEnabled = valid && !saved,
        saveTitle = stringResource(R.string.editors_book),
        onSave = {
            saved = true
            // Der Stand kann sich seit dem Öffnen geändert haben; dann bleibt die Seite offen.
            runCatching { repo.addSpecialPayment(cost.id, amount!!, date) }.onSuccess { onClose() }.onFailure {
                saved = false
                problem = it.message ?: Texts.s(R.string.sheets_change_save_failed)
            }
        },
    ) {
        FormSection(null, footer = hint) { Box(Modifier.padding(horizontal = 16.dp)) { BigAmount(text, autoFocus = true, keepSeparators = true) { text = it } } }
        FormSection(null) { FormRow(stringResource(R.string.editors_date)) { DatePill(date, latest = LocalDate.now()) { date = it } } }
    }
}

/** Ein Betrag in der Währung des Bereichs der Fixkosten. */
private fun areaMoneyOf(snapshot: Snapshot, cost: FixedCost, value: java.math.BigDecimal): String =
    de.pasukistudio.elyrabudget.data.Currencies.format(value, snapshot.household(cost.householdId)?.currency)
