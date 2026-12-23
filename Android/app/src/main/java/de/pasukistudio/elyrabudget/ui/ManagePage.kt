package de.pasukistudio.elyrabudget.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DragHandle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import de.pasukistudio.elyrabudget.R

// MARK: - Ziehen zum Sortieren

/** Der Bildausschnitt der rollenden Seite: Am Rand rollt sie beim Ziehen mit. */
class ReorderViewport(val scroll: ScrollState) {
    internal var top = 0f
    internal var bottom = Float.MAX_VALUE
}

/** Gehört an den Rahmen um den rollenden Inhalt. */
fun Modifier.reorderViewport(viewport: ReorderViewport): Modifier = onGloballyPositioned {
    viewport.top = it.positionInWindow().y
    viewport.bottom = viewport.top + it.size.height
}

/** Der Platz einer Zeile, die um [offset] verschoben ist: Sie tauscht, sobald sie die Mitte einer anderen überdeckt. */
internal fun dropIndex(heights: List<Int>, from: Int, offset: Float): Int {
    if (from !in heights.indices) return from
    val top = heights.take(from).sum() + offset
    val bottom = top + heights[from]
    var y = 0f
    var target = from
    heights.forEachIndexed { index, height ->
        val middle = y + height / 2f
        if (index < from && top < middle) return index
        if (index > from && bottom > middle) target = index
        y += height
    }
    return target
}

/**
 * Zeilen mit Ziehgriff. Die Reihenfolge ändert sich erst beim Loslassen: [onMove] bekommt dann alle Ids von oben nach
 * unten. Die Sprachausgabe bietet am Griff „Nach oben“ und „Nach unten“ an.
 */
@Composable
fun <T> ReorderColumn(
    items: List<T>, id: (T) -> String, name: (T) -> String, viewport: ReorderViewport, onMove: (List<String>) -> Unit,
    row: @Composable (item: T, handle: @Composable () -> Unit) -> Unit,
) {
    val ids by rememberUpdatedState(items.map(id))
    val move by rememberUpdatedState(onMove)
    val heights = remember { mutableStateMapOf<String, Int>() }
    val tops = remember { mutableMapOf<String, Float>() }
    var dragged by remember { mutableStateOf<String?>(null) }
    var offset by remember { mutableFloatStateOf(0f) }
    val from = dragged?.let(ids::indexOf) ?: -1
    val target = if (from < 0) -1 else dropIndex(ids.map { heights[it] ?: 0 }, from, offset)

    val edge = with(LocalDensity.current) { 32.dp.toPx() }
    LaunchedEffect(dragged) {
        val current = dragged ?: return@LaunchedEffect
        while (true) {
            withFrameNanos {}
            val top = (tops[current] ?: return@LaunchedEffect) + offset
            val bottom = top + (heights[current] ?: 0)
            val step = when {
                top < viewport.top + edge -> -edge / 4
                bottom > viewport.bottom - edge -> edge / 4
                else -> continue
            }
            // Der Finger bleibt stehen, die Liste rollt darunter weg.
            offset += viewport.scroll.scrollBy(step)
        }
    }

    Column {
        items.forEachIndexed { index, item ->
            val itemId = id(item)
            key(itemId) {
                val lifted = itemId == dragged
                val height = heights[dragged] ?: 0
                val shift by animateFloatAsState(
                    when {
                        from < 0 || lifted -> 0f
                        index in (from + 1)..target -> -height.toFloat()
                        index in target until from -> height.toFloat()
                        else -> 0f
                    },
                    label = "place",
                )
                Box(
                    Modifier.zIndex(if (lifted) 1f else 0f)
                        .onSizeChanged { heights[itemId] = it.height }
                        .onGloballyPositioned { tops[itemId] = it.positionInWindow().y }
                        // Nach dem Loslassen steht jede Zeile schon an ihrem Platz.
                        .graphicsLayer {
                            translationY = if (lifted) offset else if (from >= 0) shift else 0f
                            shadowElevation = if (lifted) 6.dp.toPx() else 0f
                        }
                        .background(MaterialTheme.colorScheme.surfaceContainer),
                ) {
                    row(item) {
                        val label = stringResource(R.string.budgets_move_named, name(item))
                        val up = stringResource(R.string.shell_move_up)
                        val down = stringResource(R.string.shell_move_down)
                        Box(
                            Modifier.size(44.dp).semantics {
                                contentDescription = label
                                customActions = listOfNotNull(
                                    CustomAccessibilityAction(up) { move(movedIds(ids, index, -1)); true }.takeIf { index > 0 },
                                    CustomAccessibilityAction(down) { move(movedIds(ids, index, 1)); true }.takeIf { index < items.lastIndex },
                                )
                            }.pointerInput(itemId) {
                                detectVerticalDragGestures(
                                    onDragStart = { offset = 0f; dragged = itemId },
                                    onDragEnd = {
                                        val start = ids.indexOf(itemId)
                                        if (dragged == itemId && start >= 0) {
                                            val end = dropIndex(ids.map { heights[it] ?: 0 }, start, offset)
                                            if (end != start) move(movedIds(ids, start, end - start))
                                        }
                                        dragged = null
                                    },
                                    onDragCancel = { dragged = null },
                                ) { change, by -> change.consume(); offset += by }
                            },
                            contentAlignment = Alignment.Center,
                        ) { Icon(Icons.Filled.DragHandle, null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f)) }
                    }
                    if (index < items.lastIndex) Box(Modifier.align(Alignment.BottomCenter)) { FormDivider() }
                }
            }
        }
    }
}

// MARK: - Verwalten

/** Ein Eintrag der Verwaltungsseite. */
data class ManageItem(val id: String, val name: String, val subtitle: String?, val icon: String, val colorHex: String)

/** Aktionen einer Zeile. */
class ManageActions(
    val edit: (String) -> Unit,
    val archive: (String) -> Unit,
    val delete: (String) -> Unit,
    /** Titel und Text der Rückfrage vor dem Löschen. */
    val deleteQuestion: (ManageItem) -> Pair<String, String>,
    /** Titel und Text der Rückfrage vor dem Archivieren; ohne sie geschieht es sofort. */
    val archiveQuestion: ((ManageItem) -> Pair<String, String>)? = null,
)

/** Die Einträge in der Reihenfolge von [ids]; was dort fehlt, steht dahinter. */
internal fun inOrder(items: List<ManageItem>, ids: List<String>?): List<ManageItem> {
    if (ids == null) return items
    val places = ids.withIndex().associate { (index, id) -> id to index }
    return items.sortedBy { places[it.id] ?: Int.MAX_VALUE }
}

/**
 * Verwalten wie in der iOS-App: ein Blatt mit Abschnitten, Reihenfolge per Ziehgriff.
 *
 * Mit [onMove] wird jede neue Reihenfolge sofort gesichert, und Bearbeiten öffnet sich über dem Blatt. Ohne sichert
 * erst der Haken mit [onSave].
 */
@Composable
fun ManagePage(
    title: String,
    sections: List<Pair<String?, List<ManageItem>>>,
    emptyTitle: String,
    emptyText: String,
    onSave: (List<String>) -> Unit,
    onClose: () -> Unit,
    actions: ManageActions,
    footer: String? = null,
    emptySymbol: String = "archivebox",
    onMove: ((List<String>) -> Unit)? = null,
) {
    var chosen by remember { mutableStateOf<List<String>?>(null) }
    // Sofort Gesichertes steht im nächsten Stand; danach gilt wieder dieser, auch bei Änderungen anderer Geräte.
    if (onMove != null) LaunchedEffect(sections) { chosen = null }
    val orders = sections.map { inOrder(it.second, chosen) }
    fun ids(changed: Int = -1, order: List<String> = emptyList()) =
        orders.flatMapIndexed { index, items -> if (index == changed) order else items.map { it.id } }
    var archiving by remember { mutableStateOf<ManageItem?>(null) }
    var deleting by remember { mutableStateOf<ManageItem?>(null) }

    AppSheet(onClose, full = true) { dismiss ->
        val done = stringResource(R.string.shell_done)
        if (onMove != null) SheetHeader(title, dismiss, closeTitle = done)
        else SheetHeader(title, dismiss, onConfirm = { onSave(ids()) }, confirmTitle = done)
        if (orders.all { it.isEmpty() }) {
            EmptyPage(emptySymbol, emptyTitle, emptyText)
            return@AppSheet
        }
        val viewport = ReorderViewport(rememberScrollState()).let { remember { it } }
        Column(
            Modifier.weight(1f).fillMaxWidth().reorderViewport(viewport).verticalScroll(viewport.scroll)
                .padding(horizontal = 16.dp).padding(top = 12.dp, bottom = 24.dp).navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(26.dp),
        ) {
            sections.forEachIndexed { index, section ->
                if (orders[index].isNotEmpty()) FormSection(section.first, footer = footer.takeIf { index == sections.lastIndex }) {
                    ReorderColumn(
                        orders[index], { it.id }, { it.name }, viewport,
                        onMove = { order -> val all = ids(index, order); chosen = all; onMove?.invoke(all) },
                    ) { item, handle ->
                        ManageRow(
                            item, handle,
                            onEdit = {
                                // Ohne sofortiges Sichern schließt die Seite zuerst und sichert die Reihenfolge.
                                if (onMove == null) onSave(ids())
                                actions.edit(item.id)
                            },
                            onArchive = { if (actions.archiveQuestion != null) archiving = item else actions.archive(item.id) },
                            onDelete = { deleting = item },
                        )
                    }
                }
            }
        }
    }
    archiving?.let { item ->
        val (question, text) = actions.archiveQuestion?.invoke(item) ?: return@let
        ConfirmDialog(question, text, stringResource(R.string.shell_archive_action), { archiving = null }) { actions.archive(item.id) }
    }
    deleting?.let { item ->
        val (question, text) = actions.deleteQuestion(item)
        ConfirmDialog(question, text, stringResource(R.string.shell_delete), { deleting = null }, destructive = true) { actions.delete(item.id) }
    }
}

@Composable
private fun ManageRow(item: ManageItem, handle: @Composable () -> Unit, onEdit: () -> Unit, onArchive: () -> Unit, onDelete: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier.fillMaxWidth().heightIn(min = 66.dp).padding(start = 16.dp, end = 6.dp, top = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        IconBadge(item.icon, item.colorHex, 42)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(item.name, style = DesignType.headline)
            if (item.subtitle != null) Text(item.subtitle, style = DesignType.caption, color = grey)
        }
        Row {
            Box {
                IconButton(onClick = { open = true }) { Icon(Icons2.of("ellipsis.circle"), stringResource(R.string.shell_actions_for, item.name), tint = grey) }
                RemovalMenu(open, { open = false }, onEdit, onArchive, onDelete)
            }
            handle()
        }
    }
}

// MARK: - Menü, Rückfrage, leere Seite

/** „Bearbeiten“, „Archivieren“ (nicht bei Archiviertem) und „Löschen“, im Kontextmenü wie in der Verwaltung. */
@Composable
internal fun RemovalMenu(open: Boolean, onDismiss: () -> Unit, onEdit: () -> Unit, onArchive: (() -> Unit)?, onDelete: () -> Unit) {
    DropdownMenu(expanded = open, onDismissRequest = onDismiss) {
        MenuAction(stringResource(R.string.shell_edit), "pencil") { onDismiss(); onEdit() }
        HorizontalDivider()
        if (onArchive != null) MenuAction(stringResource(R.string.shell_archive_action), "archivebox") { onDismiss(); onArchive() }
        DestructiveAction(stringResource(R.string.shell_delete)) { onDismiss(); onDelete() }
    }
}

/** Ein roter Eintrag eines Menüs, der etwas löscht. */
@Composable
internal fun DestructiveAction(title: String, onClick: () -> Unit) {
    val red = DesignColor.over.readable()
    DropdownMenuItem(text = { Text(title, color = red) }, leadingIcon = { Icon(Icons2.of("trash"), null, tint = red) }, onClick = onClick)
}

/** Rückfrage mit „Abbrechen“ und einer Aktion; beides schließt sie. */
@Composable
internal fun ConfirmDialog(title: String, text: String, confirm: String, onDismiss: () -> Unit, destructive: Boolean = false, onConfirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss, title = { Text(title) }, text = { Text(text) },
        confirmButton = {
            TextButton(onClick = { onDismiss(); onConfirm() }) {
                Text(confirm, color = if (destructive) DesignColor.over.readable() else MaterialTheme.colorScheme.primary)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.shell_cancel)) } },
    )
}

/** Leere Seite wie `ContentUnavailableView`: Zeichen, Titel, Erklärung und höchstens eine Aktion. */
@Composable
internal fun EmptyPage(symbol: String, title: String, text: String?, modifier: Modifier = Modifier, action: @Composable ColumnScope.() -> Unit = {}) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
    ) {
        Icon(Icons2.of(symbol), null, Modifier.size(56.dp), tint = grey)
        Text(title, style = DesignType.title2.copy(fontWeight = FontWeight.Bold), textAlign = TextAlign.Center)
        if (text != null) Text(text, style = DesignType.subheadline, color = grey, textAlign = TextAlign.Center)
        action()
    }
}
