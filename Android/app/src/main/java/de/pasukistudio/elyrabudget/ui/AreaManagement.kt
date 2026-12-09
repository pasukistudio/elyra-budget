package de.pasukistudio.elyrabudget.ui

import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.GroupAdd
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.Table

/** Die neue Reihenfolge nach dem Verschieben von [index] um [delta] Plätze; unverändert, wenn es nicht geht. */
internal fun movedIds(ids: List<String>, index: Int, delta: Int): List<String> {
    val target = index + delta
    if (index !in ids.indices || target !in ids.indices) return ids
    return ids.toMutableList().also { list -> list.add(target, list.removeAt(index)) }
}

/** „Bereiche verwalten“ (`BudgetGroupManagementView`): Liste, Reihenfolge, Beitreten, archivierte Bereiche. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AreaManagementSheet(vm: AppViewModel, snapshot: Snapshot, onEdit: (Household) -> Unit, onClose: () -> Unit) {
    var reordering by remember { mutableStateOf(false) }
    var joining by remember { mutableStateOf(false) }
    val active = snapshot.households.filter { !it.isArchived }.sortedBy { it.sortOrder }
    val archived = snapshot.households.filter { it.isArchived }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Scaffold(
            modifier = Modifier.fillMaxSize(),
            topBar = {
                TopAppBar(
                    title = { Text(stringResource(R.string.shell_area_management_title)) },
                    navigationIcon = {
                        if (active.size > 1 && !reordering) TextButton(onClick = { reordering = true }) { Text(stringResource(R.string.shell_reorder)) }
                    },
                    actions = { TextButton(onClick = { if (reordering) reordering = false else onClose() }) { Text(stringResource(R.string.shell_done)) } },
                )
            },
        ) { padding ->
            Column(
                Modifier.padding(padding).padding(16.dp).verticalScroll(rememberScrollState()).fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                FormSection(stringResource(R.string.shell_area_management_title)) {
                    active.forEachIndexed { index, area ->
                        if (index > 0) FormDivider()
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = 56.dp)
                                .let { if (reordering) it else it.clickable { onEdit(area) } }.padding(horizontal = 17.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            SquareBadge(area.iconName, area.colorHex, 34)
                            Text(area.name, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                            if (reordering) {
                                val ids = active.map { it.id }
                                IconButton(onClick = { vm.repo.reorder(Table.HOUSEHOLDS, movedIds(ids, index, -1)) }, enabled = index > 0) {
                                    Icon(Icons.Filled.ArrowUpward, stringResource(R.string.shell_area_move_up, area.name))
                                }
                                IconButton(onClick = { vm.repo.reorder(Table.HOUSEHOLDS, movedIds(ids, index, 1)) }, enabled = index < ids.lastIndex) {
                                    Icon(Icons.Filled.ArrowDownward, stringResource(R.string.shell_area_move_down, area.name))
                                }
                            } else {
                                Icon(Icons.Filled.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
                FormSection(null, footer = stringResource(R.string.shell_join_hint)) {
                    FormRow(stringResource(R.string.shell_join_area), onClick = { joining = true }) {
                        Icon(Icons.Filled.GroupAdd, null, tint = MaterialTheme.colorScheme.primary)
                    }
                }
                if (archived.isNotEmpty()) {
                    FormSection(stringResource(R.string.shell_archived_areas)) {
                        archived.forEachIndexed { index, area ->
                            if (index > 0) FormDivider()
                            Row(
                                Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 17.dp),
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                SquareBadge(area.iconName, area.colorHex, 34)
                                Text(area.name, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant)
                                TextButton(onClick = {
                                    vm.repo.archiveHousehold(area.id, false)
                                    vm.repo.reorder(Table.HOUSEHOLDS, active.map { it.id } + area.id)
                                }) { Text(stringResource(R.string.shell_restore)) }
                                // Nach der Umstellung weiß die Seite des Bereichs, was Entfernen bedeutet.
                                if (!vm.areas.isPermanent(area.id)) {
                                    IconButton(onClick = { onEdit(area) }) {
                                        Icon(Icons.Filled.Delete, stringResource(R.string.shell_delete_named, area.name), tint = MaterialTheme.colorScheme.error)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (joining) JoinSheet(vm) { joining = false }
}
