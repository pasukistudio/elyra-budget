package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.unit.sp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Snapshot
import java.time.YearMonth

// MARK: - Sparen

@Composable
fun SavingsScreen(
    snapshot: Snapshot, selected: String?, month: YearMonth, onEdit: (Editor) -> Unit,
    onOpen: (String) -> Unit = { id -> snapshot.goal(id)?.let { onEdit(Editor.Contribution(it)) } },
    onReorder: (List<String>) -> Unit = {}, sorting: Boolean = false, onSorting: (Boolean) -> Unit = {},
    onArchive: (String) -> Unit = {}, onDelete: (String) -> Unit = {},
    /** Steht oben im rollenden Inhalt. */
    header: @Composable () -> Unit = {},
) {
    val items = snapshot.goals.filter { (selected == null || it.householdId == selected) && !it.isArchived }
    if (sorting) ManagePage(
        stringResource(R.string.shell_manage),
        listOf(
            stringResource(R.string.shell_goals) to items.filter { !it.isReserve }.map { ManageItem(it.id, it.name, stringResource(R.string.shell_goal), it.iconName, it.colorHex) },
            stringResource(R.string.shell_reserves) to items.filter { it.isReserve }.map { ManageItem(it.id, it.name, stringResource(R.string.shell_free_reserve), it.iconName, it.colorHex) },
        ),
        stringResource(R.string.shell_no_active_items), stringResource(R.string.shell_create_goal_or_reserve_first), { onReorder(it); onSorting(false) }, { onSorting(false) },
        ManageActions(
            edit = { id -> snapshot.goal(id)?.let { onEdit(Editor.Saving(it, null)) } },
            archive = onArchive, delete = onDelete,
            deleteQuestion = { item ->
                val reserve = snapshot.goal(item.id)?.isReserve == true
                (if (reserve) Texts.s(R.string.shell_delete_reserve_title) else Texts.s(R.string.shell_delete_goal_title)) to goalDeletionText(item.name, reserve)
            },
        ),
    )
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    var archiving by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.Goal?>(null) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.Goal?>(null) }
    archiving?.let { g ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { archiving = null }, title = { Text(stringResource(R.string.shell_move_to_archive_title)) },
            text = { Text(stringResource(R.string.shell_archive_note, g.name)) },
            confirmButton = { androidx.compose.material3.TextButton(onClick = { onArchive(g.id); archiving = null }) { Text(stringResource(R.string.shell_archive_action)) } },
            dismissButton = { androidx.compose.material3.TextButton(onClick = { archiving = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    deleting?.let { g ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null }, title = { Text(if (g.isReserve) stringResource(R.string.shell_delete_reserve_title) else stringResource(R.string.shell_delete_goal_title)) },
            text = { Text(goalDeletionText(g.name, g.isReserve)) },
            confirmButton = { androidx.compose.material3.TextButton(onClick = { onDelete(g.id); deleting = null }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { androidx.compose.material3.TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    if (items.isEmpty()) {
        Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) { header() }
        Column(Modifier.fillMaxSize().padding(horizontal = 32.dp).padding(bottom = barSpace), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(Icons2.of("banknote"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f), modifier = Modifier.size(48.dp))
            Text(stringResource(R.string.shell_no_goals_yet), Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text(stringResource(R.string.shell_goals_empty_text), Modifier.padding(top = 4.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            var add by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
            Box(Modifier.padding(top = 20.dp)) {
                androidx.compose.material3.Button(onClick = { add = true }) { Text(stringResource(R.string.shell_add)) }
                androidx.compose.material3.DropdownMenu(expanded = add, onDismissRequest = { add = false }) {
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_goal)) }, onClick = { add = false; onEdit(Editor.Saving(null, selected, null, false)) })
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_reserve)) }, onClick = { add = false; onEdit(Editor.Saving(null, selected, null, true)) })
                }
            }
        }
        return
    }
    val asOf = month.atEndOfMonth()
    val goals = items.filter { !it.isReserve }
    val reserves = items.filter { it.isReserve }
    @Composable
    fun goalCard(goal: de.pasukistudio.elyrabudget.data.Goal) {
        val saved = goal.saved(asOf)
        val target = goal.targetAmount?.takeIf { it.signum() > 0 }
        val progress = target?.let { (saved.toDouble() / it.toDouble()).coerceIn(0.0, 1.0) } ?: 0.0
        val accent = hex(goal.colorHex)
        // Wie iOS: Wischen nach links bietet „Archivieren“ an.
        val current by androidx.compose.runtime.rememberUpdatedState(goal)
        val dismiss = androidx.compose.material3.rememberSwipeToDismissBoxState(
            confirmValueChange = { value ->
                if (value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart) archiving = current
                false
            },
        )
        androidx.compose.material3.SwipeToDismissBox(
            state = dismiss, enableDismissFromStartToEnd = false,
            backgroundContent = {
                if (dismiss.dismissDirection != androidx.compose.material3.SwipeToDismissBoxValue.Settled) {
                    Row(
                        Modifier.fillMaxSize().padding(horizontal = 16.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(18.dp))
                            .background(Ios.orange()).padding(horizontal = 20.dp),
                        horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically,
                    ) { Icon(Icons.Filled.Archive, stringResource(R.string.shell_archive_action), tint = Color.White) }
                }
            },
        ) {
        Box {
            Card(Modifier.padding(horizontal = 16.dp), radius = 18.dp, padding = 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        SquareBadge(goal.iconName, goal.colorHex, 46)
                        Text(goal.name, Modifier.weight(1f), fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(money(saved), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                            if (target != null) Text(stringResource(R.string.shell_goal_of_target, money(target)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    if (!goal.isReserve) {
                        Bar(progress, if (progress >= 1.0) Ios.green() else MaterialTheme.colorScheme.primary, height = 4.dp)
                        goal.targetDate?.let {
                            Text(stringResource(R.string.shell_goal_by, day(it)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(Icons2.of(if (goal.automatic) "arrow.triangle.2.circlepath" else "hand.tap.fill"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(16.dp))
                        Text(
                            if (goal.automatic) stringResource(R.string.shell_automatic_frequency, goal.frequency.title.lowercase(Texts.locale)) else stringResource(R.string.shell_manual_deposit),
                            Modifier.weight(1f), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        snapshot.budget(goal.budgetId)?.let { Text(it.name, style = MaterialTheme.typography.bodySmall, color = hex(it.colorHex)) }
                        androidx.compose.material3.FilledTonalButton(
                            onClick = { onEdit(Editor.Contribution(goal)) },
                            contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp, vertical = 4.dp),
                            modifier = Modifier.height(34.dp),
                        ) { Text(stringResource(R.string.shell_deposit), fontSize = 15.sp) }
                    }
                }
            }
            Box(Modifier.matchParentSize().padding(end = 120.dp).combinedClickable(onLongClick = { menuFor = goal.id }, onClick = { onOpen(goal.id) }))
            androidx.compose.material3.DropdownMenu(expanded = menuFor == goal.id, onDismissRequest = { menuFor = null }) {
                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { menuFor = null; onEdit(Editor.Saving(goal, null)) })
                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_archive_action)) }, leadingIcon = { Icon(Icons.Filled.Archive, null) }, onClick = { menuFor = null; archiving = goal })
                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menuFor = null; deleting = goal })
            }
        }
        }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(top = 8.dp, bottom = barSpace), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item(key = "header") { Box(Modifier.padding(horizontal = 16.dp)) { header() } }
        if (goals.isNotEmpty()) {
            item { Text(stringResource(R.string.shell_goals), Modifier.padding(horizontal = 32.dp, vertical = 4.dp), fontSize = 20.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            items(goals, key = { it.id }) { goalCard(it) }
        }
        if (reserves.isNotEmpty()) {
            item { Text(stringResource(R.string.shell_reserves), Modifier.padding(horizontal = 32.dp, vertical = 4.dp), fontSize = 20.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            items(reserves, key = { it.id }) { goalCard(it) }
        }
    }
}
