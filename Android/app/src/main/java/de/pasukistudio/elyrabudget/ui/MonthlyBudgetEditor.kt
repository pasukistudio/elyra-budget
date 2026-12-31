package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.MonthlyBudgetDraft
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import java.time.YearMonth

/** Der Monat in „Nur …“: das Jahr nur, wenn es nicht das laufende ist. */
internal fun monthName(month: YearMonth, now: YearMonth = YearMonth.now()): String =
    if (month.year == now.year) Texts.formatter(R.string.sheets_fmt_month).format(month) else monthTitle(month)

/** Das Budget für jeden Monat und der eigene Wert des Monats in einem Blatt (iOS `MonthlyBudgetEditorView`). */
@Composable
fun MonthlyBudgetEditor(editor: Editor.MonthlyBudget, snapshot: Snapshot, repo: Repository, onClose: () -> Unit) {
    val area = snapshot.household(editor.household.id) ?: editor.household
    val opened = remember { MonthlyBudgetDraft.of(snapshot, area, editor.month) }
    var standard by remember { mutableStateOf(opened.standard?.let(::amountText).orEmpty()) }
    var own by remember { mutableStateOf(opened.monthValue?.let(::amountText).orEmpty()) }
    var problem by remember { mutableStateOf<String?>(null) }
    val month = monthName(editor.month)
    EditorPage(
        title = stringResource(if (editor.isPrompt) R.string.sheets_monthly_set else R.string.sheets_monthly_budget),
        currency = area.currency,
        problem = problem, onProblemDismissed = { problem = null },
        // Leer und 0 sind beim Monatswert zweierlei: ohne eigenen Wert oder kein Limit.
        values = EditorValues(EditorValues.amount(standard), own.isBlank(), EditorValues.amount(own)),
        closeTitle = stringResource(if (editor.isPrompt) R.string.sheets_later else R.string.editors_cancel),
        onClose = onClose,
        saveEnabled = true,
        onSave = {
            val change = opened.copy(standard = parseAmount(standard), monthValue = parseAmount(own)).change
            runCatching { repo.saveMonthlyBudget(area.id, editor.month, change) }
                .onSuccess { onClose() }.onFailure { problem = Texts.s(R.string.sheets_monthly_save_failed) }
        },
        banner = if (!editor.isPrompt) null else { {
            Row(
                Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                val grey = MaterialTheme.colorScheme.onSurfaceVariant
                Icon(Icons2.of("calendar.badge.clock"), null, Modifier.size(20.dp), tint = grey)
                Text(stringResource(R.string.sheets_monthly_new_month, monthTitle(editor.month)), style = DesignType.subheadline, color = grey)
            }
        } },
    ) {
        FormCard {
            Row(
                Modifier.heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(Icons2.of(area.iconName), null, Modifier.size(22.dp), tint = itemColor(area.colorHex))
                Text(area.name, style = DesignType.body)
            }
        }
        FormSection(stringResource(R.string.sheets_monthly_budget), footer = stringResource(R.string.sheets_monthly_each_footer)) {
            AmountFormRow(stringResource(R.string.sheets_monthly_each), standard, { standard = it }, stringResource(R.string.editors_no_limit))
        }
        FormSection(stringResource(R.string.sheets_monthly_own), footer = stringResource(R.string.sheets_monthly_own_footer, month)) {
            AmountFormRow(stringResource(R.string.sheets_monthly_only, month), own, { own = it }, stringResource(R.string.editors_default))
            if (own.isNotBlank()) {
                FormDivider()
                Box(
                    Modifier.fillMaxWidth().clickable(role = Role.Button) { own = "" }.heightIn(min = 52.dp).padding(horizontal = 16.dp),
                    contentAlignment = Alignment.CenterStart,
                ) { Text(stringResource(R.string.sheets_monthly_use), style = DesignType.body, color = MaterialTheme.colorScheme.primary.readable()) }
            }
        }
    }
}
