package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot

// MARK: - Archiv

/** Ein archivierter Eintrag und was mit ihm geht. */
private class ArchiveEntry(
    val id: String, val icon: String, val colorHex: String, val title: String, val subtitle: String,
    val deleteTitle: String, val deleteText: String, val restore: () -> Unit, val delete: () -> Unit,
)

/**
 * Das Archiv des gewählten Bereichs: Budgets (iOS `ArchivedBudgetsView`) oder Sparziele und Rücklagen
 * (`ArchivedSavingsView`). Ohne [household] zeigt es alle Bereiche.
 */
@Composable
fun ArchiveScreen(snapshot: Snapshot, repo: Repository, onBack: () -> Unit, budgetsOnly: Boolean = false, household: String? = null) {
    val entries = if (budgetsOnly) snapshot.archivedBudgets(household).map { b ->
        ArchiveEntry(
            b.id, b.iconName, b.colorHex, b.name, limitText(snapshot, b),
            stringResource(R.string.shell_delete_budget_title), budgetDeletionText(snapshot, b), { repo.restoreBudget(b.id) }, { repo.deleteBudget(b.id) },
        )
    } else snapshot.goals.filter { it.isArchived && (household == null || it.householdId == household) }.map { g ->
        ArchiveEntry(
            g.id, g.iconName, g.colorHex, g.name, stringResource(if (g.isReserve) R.string.shell_free_reserve else R.string.shell_goal),
            stringResource(R.string.shell_delete_archived_title), goalDeletionText(g.name, g.isReserve), { repo.archiveGoal(g.id, false) }, { repo.deleteGoal(g.id) },
        )
    }
    var deleting by remember { mutableStateOf<ArchiveEntry?>(null) }
    AppSheet(onBack, full = true) { dismiss ->
        SheetHeader(stringResource(if (budgetsOnly) R.string.shell_archived_budgets else R.string.shell_archive), dismiss, closeTitle = stringResource(R.string.shell_done))
        if (entries.isEmpty()) {
            EmptyPage(
                "archivebox", stringResource(if (budgetsOnly) R.string.shell_no_archived_budgets else R.string.shell_archive_empty),
                stringResource(if (budgetsOnly) R.string.shell_archived_budgets_hint else R.string.shell_archive_hint),
            )
        } else Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 12.dp, bottom = 24.dp).navigationBarsPadding(),
        ) {
            FormCard {
                entries.forEachIndexed { index, entry ->
                    key(entry.id) {
                        if (index > 0) FormDivider()
                        ArchiveRow(entry) { deleting = entry }
                    }
                }
            }
        }
    }
    deleting?.let { entry ->
        ConfirmDialog(entry.deleteTitle, entry.deleteText, stringResource(R.string.shell_delete), { deleting = null }, destructive = true, onConfirm = entry.delete)
    }
}

/** Nach rechts wischen stellt wieder her, nach links fragt nach dem Löschen; beides steht auch im Menü. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ArchiveRow(entry: ArchiveEntry, onDelete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val current by rememberUpdatedState(entry)
    val delete by rememberUpdatedState(onDelete)
    val swipe = rememberSwipeToDismissBoxState(
        confirmValueChange = { value ->
            when (value) {
                SwipeToDismissBoxValue.StartToEnd -> current.restore()
                SwipeToDismissBoxValue.EndToStart -> delete()
                SwipeToDismissBoxValue.Settled -> Unit
            }
            // Die Zeile federt zurück; Wiederhergestelltes verschwindet mit dem neuen Stand.
            value == SwipeToDismissBoxValue.Settled
        },
        positionalThreshold = { it * 0.35f },
    )
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    SwipeToDismissBox(
        swipe,
        backgroundContent = {
            val restoring = swipe.dismissDirection == SwipeToDismissBoxValue.StartToEnd
            if (swipe.dismissDirection != SwipeToDismissBoxValue.Settled) Box(
                Modifier.fillMaxSize().background(if (restoring) DesignColor.ok else DesignColor.over).padding(horizontal = 24.dp),
                contentAlignment = if (restoring) Alignment.CenterStart else Alignment.CenterEnd,
            ) { Icon(Icons2.of(if (restoring) "arrow.uturn.backward" else "trash"), null, tint = Color.White) }
        },
    ) {
        Box(Modifier.background(MaterialTheme.colorScheme.surfaceContainer)) {
            Row(
                Modifier.fillMaxWidth().combinedClickable(onLongClick = { menu = true }, onClick = { menu = true }).padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                IconBadge(entry.icon, entry.colorHex, 40)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(entry.title, style = DesignType.headline, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(entry.subtitle, style = DesignType.caption, color = grey)
                }
                Icon(Icons2.of("archivebox.fill"), null, Modifier.size(16.dp), tint = grey)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                MenuAction(stringResource(R.string.shell_restore), "arrow.uturn.backward") { menu = false; entry.restore() }
                DestructiveAction(stringResource(R.string.shell_delete_permanently)) { menu = false; onDelete() }
            }
        }
    }
}
