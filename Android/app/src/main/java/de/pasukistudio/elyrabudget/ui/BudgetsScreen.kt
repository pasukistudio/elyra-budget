package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.PieChart
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Snapshot
import java.time.YearMonth

// MARK: - Budgets

@Composable
fun BudgetsScreen(
    snapshot: Snapshot, selected: String?, month: YearMonth, onEdit: (Editor) -> Unit,
    onOpen: (de.pasukistudio.elyrabudget.data.Budget) -> Unit = { onEdit(Editor.BudgetItem(it, null)) },
    onReorder: (List<String>) -> Unit = {}, sorting: Boolean = false, onSorting: (Boolean) -> Unit = {},
    onArchive: (String) -> Unit = {}, onDelete: (String) -> Unit = {},
) {
    val items = snapshot.budgets.filter { (selected == null || it.householdId == selected) && !it.isArchived }
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.Budget?>(null) }
    if (sorting) ManagePage(
        stringResource(R.string.shell_manage_budgets), listOf(null to items.map { ManageItem(it.id, it.name, null, it.iconName, it.colorHex) }),
        stringResource(R.string.shell_no_budgets), stringResource(R.string.shell_create_budget_first), { onReorder(it); onSorting(false) }, { onSorting(false) },
        ManageActions(
            edit = { id -> snapshot.budget(id)?.let { onEdit(Editor.BudgetItem(it, null)) } },
            archive = onArchive, delete = onDelete,
            deleteQuestion = { Texts.s(R.string.shell_delete_budget_title) to budgetDeletionText(it.name) },
        ),
    )
    deleting?.let { b ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(stringResource(R.string.shell_delete_budget_title)) },
            text = { Text(budgetDeletionText(b.name)) },
            confirmButton = { TextButton(onClick = { deleting = null; onDelete(b.id) }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    if (items.isEmpty()) {
        Column(Modifier.fillMaxSize().padding(bottom = barSpace), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(Icons.Filled.PieChart, null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f), modifier = Modifier.size(48.dp))
            Text(stringResource(R.string.shell_no_budgets_yet), Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text(
                stringResource(R.string.shell_budgets_empty_text), Modifier.padding(horizontal = 32.dp).padding(top = 4.dp),
                color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            )
            Button(onClick = { onEdit(Editor.BudgetItem(null, selected)) }, Modifier.padding(top = 16.dp)) { Text(stringResource(R.string.shell_create_budget)) }
        }
        return
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        items(items, key = { it.id }) { budget ->
            val usage = snapshot.budgetUsage(budget.id, month)
            val progress = if (budget.limit.signum() > 0) (usage.toDouble() / budget.limit.toDouble()).coerceIn(0.0, 1.0) else 0.0
            val accent = hex(budget.colorHex)
            Box {
                Card(Modifier, radius = 18.dp, padding = 16.dp, outline = true, onClick = { onOpen(budget) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            SquareBadge(budget.iconName, budget.colorHex, 46)
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(budget.name, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                if (selected == null && snapshot.households.size > 1) {
                                    Text(snapshot.householdName(budget.householdId), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                                }
                            }
                            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(money(usage), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                                Text(
                                    if (budget.limit.signum() > 0) stringResource(R.string.shell_of_amount, money(budget.limit)) else stringResource(R.string.shell_no_limit),
                                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        if (budget.limit.signum() > 0) {
                            val rest = budget.limit - usage
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Bar(progress, accent, height = 4.dp)
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                    Text(
                                        if (rest.signum() >= 0) stringResource(R.string.shell_available_amount, money(rest.abs())) else stringResource(R.string.shell_over_limit_amount, money(rest.abs())),
                                        style = MaterialTheme.typography.bodyLarge, color = if (rest.signum() >= 0) MaterialTheme.colorScheme.onSurfaceVariant else Ios.red(),
                                    )
                                    Text(
                                        stringResource(R.string.shell_percent_used, usedPercent(usage, budget.limit)),
                                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            }
                        }
                    }
                }
                Box(Modifier.matchParentSize().combinedClickable(onLongClick = { menuFor = budget.id }, onClick = { onOpen(budget) }))
                androidx.compose.material3.DropdownMenu(expanded = menuFor == budget.id, onDismissRequest = { menuFor = null }) {
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { menuFor = null; onEdit(Editor.BudgetItem(budget, null)) })
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_archive_action)) }, leadingIcon = { Icon(Icons.Filled.Archive, null) }, onClick = { menuFor = null; onArchive(budget.id) })
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menuFor = null; deleting = budget })
                }
            }
        }
        item { androidx.compose.foundation.layout.Spacer(Modifier.height(barSpace - 16.dp)) }
    }
}
