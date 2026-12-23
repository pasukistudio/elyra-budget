package de.pasukistudio.elyrabudget.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.Delete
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
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot

// MARK: - Archiv

@Composable
fun ArchiveScreen(snapshot: Snapshot, repo: Repository, onBack: () -> Unit, budgetsOnly: Boolean = false) {
    BackHandler(onBack = onBack)
    val budgets = snapshot.budgets.filter { it.isArchived }.sortedBy { it.name.lowercase() }
    val goals = if (budgetsOnly) emptyList() else snapshot.goals.filter { it.isArchived }
    val areas = if (budgetsOnly) emptyList() else snapshot.households.filter { it.isArchived }
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Spacer(Modifier.weight(1f))
            Text(if (budgetsOnly) stringResource(R.string.shell_archived_budgets) else stringResource(R.string.shell_archive), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Box(Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
                Text(stringResource(R.string.shell_done), color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.SemiBold, modifier = Modifier.clickable(onClick = onBack).padding(8.dp))
            }
        }
        if (budgets.isEmpty() && goals.isEmpty() && areas.isEmpty()) {
            Column(Modifier.fillMaxSize().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Icon(Icons.Filled.Archive, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(48.dp))
                Spacer(Modifier.height(12.dp))
                Text(if (budgetsOnly) stringResource(R.string.shell_no_archived_budgets) else stringResource(R.string.shell_archive_empty), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                run {
                    Spacer(Modifier.height(6.dp))
                    Text(if (budgetsOnly) stringResource(R.string.shell_archived_budgets_hint) else stringResource(R.string.shell_archive_hint), textAlign = androidx.compose.ui.text.style.TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        } else LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            if (budgets.isNotEmpty()) item {
                ArchiveGroup(if (budgetsOnly) null else stringResource(R.string.shell_budgets)) {
                    budgets.forEachIndexed { i, b ->
                        ArchiveRow(b.iconName, b.colorHex, b.name, if (b.limit.signum() > 0) money(b.limit) else stringResource(R.string.shell_no_limit),
                            stringResource(R.string.shell_delete_budget_permanently_title), stringResource(R.string.shell_budget_deleted_note, b.name),
                            onRestore = { repo.archiveBudget(b.id, false) }, onDelete = { repo.deleteBudget(b.id) })
                        if (i < budgets.lastIndex) FormDivider()
                    }
                }
            }
            if (goals.isNotEmpty()) item {
                ArchiveGroup(stringResource(R.string.shell_goals)) {
                    goals.forEachIndexed { i, g ->
                        ArchiveRow(g.iconName, g.colorHex, g.name, snapshot.household(g.householdId)?.name,
                            stringResource(R.string.shell_delete_archived_title), goalDeletionText(g.name, g.isReserve),
                            onRestore = { repo.archiveGoal(g.id, false) }, onDelete = { repo.deleteGoal(g.id) })
                        if (i < goals.lastIndex) FormDivider()
                    }
                }
            }
            if (areas.isNotEmpty()) item {
                ArchiveGroup(stringResource(R.string.shell_areas)) {
                    areas.forEachIndexed { i, a ->
                        ArchiveRow(a.iconName, a.colorHex, a.name, null, "", "", onRestore = { repo.archiveHousehold(a.id, false) }, onDelete = null)
                        if (i < areas.lastIndex) FormDivider()
                    }
                }
            }
        }
    }
}

@Composable
private fun ArchiveGroup(title: String?, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (title != null) Text(title, Modifier.padding(horizontal = 4.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        FormCard { content() }
    }
}

@Composable
private fun ArchiveRow(icon: String, color: String, title: String, subtitle: String?, confirmTitle: String, confirmText: String, onRestore: () -> Unit, onDelete: (() -> Unit)?) {
    var menu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    var confirm by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    Box {
        Row(
            Modifier.fillMaxWidth().clickable { menu = true }.padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SquareBadge(icon, color, 40)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Icon(Icons.Filled.Archive, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(16.dp))
        }
        androidx.compose.material3.DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_restore)) }, leadingIcon = { Icon(Icons2.of("arrow.uturn.backward"), null) }, onClick = { menu = false; onRestore() })
            if (onDelete != null) androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete_permanently), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menu = false; confirm = true })
        }
    }
    if (confirm && onDelete != null) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(confirmTitle) },
            text = { Text(confirmText) },
            confirmButton = { TextButton(onClick = { confirm = false; onDelete() }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
}
