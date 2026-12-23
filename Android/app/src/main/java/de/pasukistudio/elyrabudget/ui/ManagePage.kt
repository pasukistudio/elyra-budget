package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R

/** Ein Eintrag der Verwalten-Seite. */
data class ManageItem(val id: String, val name: String, val subtitle: String?, val icon: String, val colorHex: String)

/** Was das „…“-Menü einer Zeile der Verwalten-Seite tut, wie in der iOS-App. */
class ManageActions(
    val edit: (String) -> Unit,
    val archive: (String) -> Unit,
    val delete: (String) -> Unit,
    /** Titel und Text der Rückfrage vor dem Löschen. */
    val deleteQuestion: (ManageItem) -> Pair<String, String>,
)

/** Verwalten wie in der iOS-App: Seite mit Abschnitten, Reihenfolge per Pfeilen, „Fertig“ sichert. */
@androidx.compose.runtime.Composable
fun ManagePage(
    title: String,
    sections: List<Pair<String?, List<ManageItem>>>,
    emptyTitle: String,
    emptyText: String,
    onSave: (List<String>) -> Unit,
    onClose: () -> Unit,
    actions: ManageActions,
) {
    val orders = androidx.compose.runtime.remember { sections.map { s -> androidx.compose.runtime.mutableStateListOf(*s.second.toTypedArray()) } }
    androidx.compose.ui.window.Dialog(
        onDismissRequest = onClose,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        val window = (androidx.compose.ui.platform.LocalView.current.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window
        val dark = LocalDark.current
        androidx.compose.runtime.SideEffect {
            window?.let { androidx.core.view.WindowCompat.getInsetsController(it, it.decorView).isAppearanceLightStatusBars = !dark }
        }
        var menuFor by remember { mutableStateOf<String?>(null) }
        var deleting by remember { mutableStateOf<ManageItem?>(null) }
        fun remove(id: String) = orders.forEach { order -> order.removeAll { it.id == id } }
        deleting?.let { item ->
            val (question, text) = actions.deleteQuestion(item)
            androidx.compose.material3.AlertDialog(
                onDismissRequest = { deleting = null }, title = { Text(question) }, text = { Text(text) },
                confirmButton = {
                    androidx.compose.material3.TextButton(onClick = { deleting = null; remove(item.id); actions.delete(item.id) }) {
                        Text(stringResource(R.string.shell_delete), color = MaterialTheme.colorScheme.error)
                    }
                },
                dismissButton = { androidx.compose.material3.TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
            )
        }
        androidx.compose.material3.Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.fillMaxSize().statusBarsPadding()) {
                Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
                    Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    BarPill(stringResource(R.string.shell_done), true, { onSave(orders.flatMap { o -> o.map { it.id } }) }, Modifier.align(Alignment.CenterEnd))
                }
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(horizontal = 17.dp).padding(top = 18.dp, bottom = 44.dp),
                    verticalArrangement = Arrangement.spacedBy(26.dp),
                ) {
                    if (orders.all { it.isEmpty() }) {
                        FormCard {
                            Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(emptyTitle, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                                Text(emptyText, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                            }
                        }
                    }
                    sections.forEachIndexed { sectionIndex, section ->
                        val order = orders[sectionIndex]
                        if (order.isNotEmpty()) FormSection(section.first) {
                            order.forEachIndexed { i, item ->
                                Row(
                                    Modifier.fillMaxWidth().heightIn(min = 68.dp).padding(horizontal = 17.dp, vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    IconBadge(item.icon, item.colorHex, 38)
                                    Column(Modifier.weight(1f)) {
                                        Text(item.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                        if (item.subtitle != null) Text(item.subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                    androidx.compose.material3.IconButton(enabled = i > 0, onClick = { val t = order[i]; order[i] = order[i - 1]; order[i - 1] = t }) {
                                        Icon(androidx.compose.material.icons.Icons.Filled.KeyboardArrowUp, stringResource(R.string.shell_move_up))
                                    }
                                    androidx.compose.material3.IconButton(enabled = i < order.lastIndex, onClick = { val t = order[i]; order[i] = order[i + 1]; order[i + 1] = t }) {
                                        Icon(androidx.compose.material.icons.Icons.Filled.KeyboardArrowDown, stringResource(R.string.shell_move_down))
                                    }
                                    Box {
                                        androidx.compose.material3.IconButton(onClick = { menuFor = item.id }) {
                                            Icon(Icons.Filled.MoreHoriz, stringResource(R.string.shell_actions_for, item.name))
                                        }
                                        androidx.compose.material3.DropdownMenu(expanded = menuFor == item.id, onDismissRequest = { menuFor = null }) {
                                            androidx.compose.material3.DropdownMenuItem(
                                                text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) },
                                                // Die Seite schließt zuerst und sichert die Reihenfolge.
                                                onClick = { menuFor = null; onSave(orders.flatMap { o -> o.map { it.id } }); actions.edit(item.id) },
                                            )
                                            androidx.compose.material3.DropdownMenuItem(
                                                text = { Text(stringResource(R.string.shell_archive_action)) }, leadingIcon = { Icon(Icons.Filled.Archive, null) },
                                                onClick = { menuFor = null; remove(item.id); actions.archive(item.id) },
                                            )
                                            androidx.compose.material3.HorizontalDivider()
                                            androidx.compose.material3.DropdownMenuItem(
                                                text = { Text(stringResource(R.string.shell_delete), color = MaterialTheme.colorScheme.error) },
                                                leadingIcon = { Icon(Icons.Filled.Delete, null, tint = MaterialTheme.colorScheme.error) },
                                                onClick = { menuFor = null; deleting = item },
                                            )
                                        }
                                    }
                                }
                                if (i < order.lastIndex) FormDivider()
                            }
                        }
                    }
                }
            }
        }
    }
}
