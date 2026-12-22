package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.BudgetMonthFigures
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import java.time.YearMonth

// MARK: - Budget-Detail

@Composable
fun BudgetDetailScreen(
    snapshot: Snapshot, budget: Budget, month: YearMonth, onMonth: (YearMonth) -> Unit,
    onEdit: (Editor) -> Unit, onBack: () -> Unit, onDelete: (String) -> Unit = {},
) {
    androidx.activity.compose.BackHandler(onBack = onBack)
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<Tx?>(null) }
    val current = snapshot.budget(budget.id) ?: budget
    val accent = hex(current.colorHex)
    val rows = snapshot.transactions.filter { it.budgetId == current.id && YearMonth.from(it.date) == month }
        .sortedWith(compareByDescending<Tx> { it.date }.thenByDescending { it.bookedAt })
    deleting?.let { tx ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(stringResource(R.string.shell_delete_transaction_title)) },
            text = { Text(transactionDeletionText(tx.title, tx.hasReceipt, tx.hasLinkedContribution)) },
            confirmButton = { androidx.compose.material3.TextButton(onClick = { deleting = null; onDelete(tx.id) }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { androidx.compose.material3.TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    val figures = BudgetMonthFigures.of(current, rows)
    val expense = figures.countedExpenses
    val refund = figures.refunds
    val occupied = figures.occupied
    val remaining = current.limit - occupied
    val progress = if (current.limit.signum() > 0) (occupied.toDouble() / current.limit.toDouble()).coerceIn(0.0, 1.0) else 0.0
    fun newTransaction() = onEdit(Editor.Transaction(null, current.householdId, current.id))
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
                Box(Modifier.align(Alignment.CenterStart)) {
                    RoundBarButton(stringResource(R.string.shell_back), onBack) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, null, tint = MaterialTheme.colorScheme.primary) }
                }
                MonthControl(month, onMonth)
                Box(Modifier.align(Alignment.CenterEnd)) {
                    RoundBarButton(stringResource(R.string.shell_new_transaction), { newTransaction() }) { PlusIcon() }
                }
            }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(start = 17.dp, end = 17.dp, top = 14.dp, bottom = barSpace), verticalArrangement = Arrangement.spacedBy(24.dp)) {
                item {
                    FormCard {
                        Column(Modifier.padding(horizontal = 17.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(15.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Box(Modifier.size(44.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(12.dp)).background(accent.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
                                    Icon(Icons2.of(current.iconName), null, tint = accent, modifier = Modifier.size(20.dp))
                                }
                                Column(Modifier.weight(1f)) {
                                    Text(current.name, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, maxLines = 1)
                                    Text(stringResource(R.string.shell_budget_overview), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                androidx.compose.material3.FilledTonalButton(
                                    onClick = { onEdit(Editor.BudgetItem(current, null)) },
                                    colors = androidx.compose.material3.ButtonDefaults.filledTonalButtonColors(containerColor = accent.copy(alpha = 0.15f), contentColor = accent),
                                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 12.dp), modifier = Modifier.height(32.dp),
                                ) {
                                    Icon(Icons.Filled.Edit, null, modifier = Modifier.size(12.dp))
                                    Text(stringResource(R.string.shell_edit), Modifier.padding(start = 4.dp), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
                                }
                            }
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                SummaryValue(OverviewTexts.BUDGET_EXPENSES, money(expense), Alignment.Start, Color.Unspecified)
                                SummaryValue(stringResource(R.string.shell_refunds), money(refund), Alignment.End, if (refund.signum() > 0) Ios.green() else Color.Unspecified)
                            }
                            if (figures.notCounted.signum() > 0) {
                                Text(stringResource(R.string.shell_not_counted, money(figures.notCounted)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                SummaryValue(stringResource(R.string.shell_total_used), money(occupied), Alignment.Start, if (occupied.signum() < 0) Ios.green() else Color.Unspecified, prominent = true)
                                if (current.limit.signum() > 0) SummaryValue(stringResource(R.string.shell_remaining), money(remaining), Alignment.End, if (remaining.signum() < 0) Ios.red() else accent, prominent = true)
                            }
                            if (current.limit.signum() > 0) {
                                Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                                    Bar(progress, if (remaining.signum() < 0) Ios.red() else accent, height = 4.dp)
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                        Text(stringResource(R.string.shell_limit), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                        Text(money(current.limit), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                    }
                }
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(OverviewTexts.BUDGET_BOOKINGS, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Icon(Icons.Filled.Add, stringResource(R.string.shell_add_transaction), tint = accent, modifier = Modifier.size(24.dp).clickable { newTransaction() })
                        }
                        FormCard {
                            if (rows.isEmpty()) Text(OverviewTexts.BUDGET_NO_BOOKINGS, Modifier.padding(horizontal = 17.dp, vertical = 20.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            rows.forEachIndexed { i, t ->
                                val tone = when (t.type) {
                                    TransactionType.EXPENSE -> Color.Unspecified
                                    TransactionType.INCOME -> Ios.green()
                                    TransactionType.REFUND -> if (LocalDark.current) Color(0xFF0A84FF) else Color(0xFF007AFF)
                                }
                                Box {
                                Row(
                                    Modifier.fillMaxWidth().heightIn(min = 76.dp)
                                        .combinedClickable(onLongClick = { menuFor = t.id }, onClick = { onEdit(Editor.Transaction(t, null)) })
                                        .padding(horizontal = 17.dp),
                                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(13.dp),
                                ) {
                                    Box(Modifier.size(46.dp).clip(androidx.compose.foundation.shape.CircleShape).background(accent.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
                                        Icon(Icons2.of(current.iconName), null, tint = accent, modifier = Modifier.size(20.dp))
                                    }
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(t.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                        Text(t.type.title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                                    }
                                    Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(money(t.signed), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = tone, maxLines = 1)
                                        Text(Texts.formatter(R.string.shell_fmt_date_long_year).format(t.date), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                                androidx.compose.material3.DropdownMenu(expanded = menuFor == t.id, onDismissRequest = { menuFor = null }) {
                                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { menuFor = null; onEdit(Editor.Transaction(t, null)) })
                                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menuFor = null; deleting = t })
                                }
                                }
                                if (i < rows.lastIndex) HorizontalDivider(Modifier.padding(start = 72.dp, end = 17.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SummaryValue(title: String, value: String, align: Alignment.Horizontal, color: Color, prominent: Boolean = false) {
    Column(horizontalAlignment = align, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
        Text(value, style = if (prominent) MaterialTheme.typography.titleLarge else MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = color, maxLines = 1)
    }
}
