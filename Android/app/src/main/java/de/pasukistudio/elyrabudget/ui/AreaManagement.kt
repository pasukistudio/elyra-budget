package de.pasukistudio.elyrabudget.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus

/** Die neue Reihenfolge nach dem Verschieben von [index] um [delta] Plätze; unverändert, wenn es nicht geht. */
internal fun movedIds(ids: List<String>, index: Int, delta: Int): List<String> {
    val target = index + delta
    if (index !in ids.indices || target !in ids.indices) return ids
    return ids.toMutableList().also { list -> list.add(target, list.removeAt(index)) }
}

/** „Bereiche“ (iOS `BudgetGroupManagementView`): Liste mit Reihenfolge, neuer Bereich, Beitreten und das Archiv als eigene Seite. */
@Composable
fun AreaManagementSheet(vm: AppViewModel, snapshot: Snapshot, onEdit: (Household) -> Unit, onNew: () -> Unit, onClose: () -> Unit) {
    var archive by remember { mutableStateOf(false) }
    var joining by remember { mutableStateOf(false) }
    val active = snapshot.households.filter { !it.isArchived }.sortedBy { it.sortOrder }
    AppSheet(onClose, full = true) { dismiss ->
        if (archive) {
            BackHandler { archive = false }
            SheetHeader(stringResource(R.string.shell_archived_areas), { archive = false }, back = true)
            ArchivedAreas(vm, snapshot, active, onEdit, Modifier.weight(1f))
        } else AreaList(vm, active, onEdit, onNew, { joining = true }, { archive = true }, dismiss, Modifier.weight(1f))
    }
    if (joining) JoinSheet(vm) { joining = false }
}

@Composable
private fun AreaList(
    vm: AppViewModel, active: List<Household>, onEdit: (Household) -> Unit, onNew: () -> Unit, onJoin: () -> Unit, onArchive: () -> Unit,
    dismiss: () -> Unit, modifier: Modifier,
) {
    var reordering by remember { mutableStateOf(false) }
    var chosen by remember { mutableStateOf<List<String>?>(null) }
    LaunchedEffect(active) { chosen = null }
    val areas = chosen?.let { ids -> active.sortedBy { ids.indexOf(it.id) } } ?: active
    // Nur gelesen: wer sonst noch in einem Bereich ist, für die Zeile.
    val sharing = remember { mutableStateMapOf<String, AccountAreaStatus>() }
    LaunchedEffect(active.map { it.id }) { for (area in active) sharing[area.id] = vm.areas.status(area.id) }

    Box(contentAlignment = Alignment.CenterStart) {
        // Beim Sortieren beendet der Haken zuerst das Sortieren.
        SheetHeader(
            stringResource(R.string.budgets_areas_title), null,
            onConfirm = { if (reordering) reordering = false else dismiss() }, confirmTitle = stringResource(R.string.shell_done),
        )
        if (active.size > 1 && !reordering) Box(Modifier.padding(start = 16.dp)) {
            val label = stringResource(R.string.shell_reorder)
            if (isLargeType()) RoundBarButton(label, { reordering = true }) { BarIcon("arrow.up.arrow.down") }
            else BarPill(label, true, { reordering = true })
        }
    }
    val viewport = ReorderViewport(rememberScrollState()).let { remember { it } }
    Column(
        modifier.fillMaxWidth().reorderViewport(viewport).verticalScroll(viewport.scroll).padding(horizontal = 16.dp)
            .padding(top = 12.dp, bottom = 24.dp).navigationBarsPadding(),
        verticalArrangement = Arrangement.spacedBy(26.dp),
    ) {
        FormSection(null, footer = stringResource(R.string.budgets_areas_footer)) {
            ReorderColumn(
                areas, { it.id }, { it.name }, viewport, onMove = { chosen = it; vm.repo.reorder(Table.HOUSEHOLDS, it) },
            ) { area, handle ->
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 56.dp)
                        .clickable(enabled = !reordering, onClickLabel = stringResource(R.string.budgets_area_hint)) { onEdit(area) }
                        .padding(start = 16.dp, end = if (reordering) 6.dp else 14.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    val budget = area.standardMonthlyBudget.takeIf { it.signum() > 0 }
                    MoneyRow(
                        area.iconName, itemColor(area.colorHex), area.name, areaSharingText(sharing[area.id] ?: AccountAreaStatus.Checking).orEmpty(),
                        budget?.let { Currencies.format(it, area.currency) }.orEmpty(), Modifier.weight(1f),
                        note = budget?.let { stringResource(R.string.budgets_per_month) },
                    )
                    if (reordering) handle() else Chevron()
                }
            }
        }
        Box(Modifier.alpha(if (reordering) 0.4f else 1f)) {
            FormSection(null, footer = stringResource(R.string.shell_join_hint)) {
                ActionRow(stringResource(R.string.budgets_new_area), "plus", !reordering, onNew)
                FormDivider()
                ActionRow(stringResource(R.string.shell_join_area), "person.crop.circle.badge.plus", !reordering, onJoin)
                FormDivider()
                ActionRow(stringResource(R.string.shell_archived_areas), "archivebox", !reordering, onArchive)
            }
        }
    }
}

@Composable
private fun ActionRow(title: String, symbol: String, enabled: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(enabled = enabled, onClick = onClick).padding(start = 16.dp, end = 14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(Icons2.of(symbol), null, tint = MaterialTheme.colorScheme.primary.readable())
        Text(title, Modifier.weight(1f), style = DesignType.body)
        Chevron()
    }
}

@Composable
private fun ArchivedAreas(vm: AppViewModel, snapshot: Snapshot, active: List<Household>, onEdit: (Household) -> Unit, modifier: Modifier) {
    val archived = snapshot.households.filter { it.isArchived }
    if (archived.isEmpty()) {
        EmptyPage("archivebox", stringResource(R.string.budgets_no_archived_areas), null, modifier)
        return
    }
    Column(modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 12.dp, bottom = 24.dp).navigationBarsPadding()) {
        FormCard {
            archived.forEachIndexed { index, area ->
                if (index > 0) FormDivider()
                AdaptiveStack(Modifier.heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 8.dp)) {
                    IconTile(area.iconName, itemColor(area.colorHex), size = 34.dp)
                    Text(area.name, Modifier.fill(), style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton(onClick = {
                            vm.repo.archiveHousehold(area.id, false)
                            vm.repo.reorder(Table.HOUSEHOLDS, active.map { it.id } + area.id)
                        }) { Text(stringResource(R.string.shell_restore)) }
                        // Die Seite des Bereichs weiß, was Entfernen bedeutet.
                        if (!vm.areas.isPermanent(area.id)) IconButton(onClick = { onEdit(area) }) {
                            Icon(Icons2.of("trash"), stringResource(R.string.shell_delete_named, area.name), tint = DesignColor.over)
                        }
                    }
                }
            }
        }
    }
}
