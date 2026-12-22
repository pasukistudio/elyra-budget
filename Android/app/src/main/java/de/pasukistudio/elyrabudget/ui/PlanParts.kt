package de.pasukistudio.elyrabudget.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

// Bausteine der Seiten unter „Planen“.

/** Eine Aktion einer Karte oder Zeile: im Menü, hinter dem Wischen und für die Sprachausgabe. */
class PlanAction(val title: String, val symbol: String, val destructive: Boolean = false, val run: () -> Unit)

/** Das Menü einer Karte; Löschen steht rot am Ende. */
@Composable
fun PlanMenu(expanded: Boolean, actions: List<PlanAction>, onDismiss: () -> Unit) {
    DropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        for (action in actions) {
            if (!action.destructive) MenuAction(action.title, action.symbol) { onDismiss(); action.run() }
            else {
                Divider()
                val red = DesignColor.over.readable()
                DropdownMenuItem(
                    text = { Text(action.title, color = red) }, leadingIcon = { Icon(Icons2.of(action.symbol), null, tint = red) },
                    onClick = { onDismiss(); action.run() },
                )
            }
        }
    }
}

/**
 * Inhalt einer Karte mit Menü per Langdruck. Nach links gewischt zeigt er die Knöpfe aus `swipe`, der erste außen.
 * `openRow` teilen sich die Zeilen einer Liste: Es steht immer nur eine offen.
 */
@Composable
fun ActionRow(
    id: String,
    openRow: MutableState<String?>,
    menu: List<PlanAction>,
    modifier: Modifier = Modifier,
    swipe: List<PlanAction> = emptyList(),
    onClick: (() -> Unit)? = null,
    clickLabel: String? = null,
    content: @Composable () -> Unit,
) {
    var showsMenu by remember { mutableStateOf(false) }
    val offset = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()
    val width = with(LocalDensity.current) { 84.dp.toPx() } * swipe.size
    val revealed by remember { derivedStateOf { offset.value < 0f } }
    val isOpen = openRow.value == id
    LaunchedEffect(isOpen, width) { offset.animateTo(if (isOpen) -width else 0f) }
    val drag = rememberDraggableState { delta -> scope.launch { offset.snapTo((offset.value + delta).coerceIn(-width, 0f)) } }
    Box(modifier.fillMaxWidth()) {
        if (revealed) {
            Row(Modifier.matchParentSize(), horizontalArrangement = Arrangement.End) {
                for (action in swipe.reversed()) {
                    // Nicht die Akzentfarbe: Sie kann selbst rot sein.
                    val color = if (action.destructive) DesignColor.over else Color(0xFF8E8E93)
                    Column(
                        Modifier.width(84.dp).fillMaxHeight().background(color).clickable { openRow.value = null; action.run() }.padding(horizontal = 4.dp),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
                    ) {
                        Icon(Icons2.of(action.symbol), null, Modifier.size(24.dp), tint = color.onColor)
                        ShrinkingText(action.title, DesignType.caption, color = color.onColor)
                    }
                }
            }
        }
        Box(
            Modifier.fillMaxWidth().offset { IntOffset(offset.value.roundToInt(), 0) }
                .draggable(
                    drag, Orientation.Horizontal, enabled = swipe.isNotEmpty(),
                    onDragStarted = { if (openRow.value != id) openRow.value = null },
                    onDragStopped = { velocity ->
                        val opens = if (kotlin.math.abs(velocity) > 800f) velocity < 0 else offset.value < -width / 2
                        openRow.value = if (opens) id else null
                        offset.animateTo(if (opens) -width else 0f)
                    },
                )
                .background(MaterialTheme.colorScheme.surfaceContainer)
                .semantics { customActions = menu.map { CustomAccessibilityAction(it.title) { it.run(); true } } }
                .combinedClickable(
                    onClickLabel = clickLabel, onLongClick = { showsMenu = true },
                    onClick = { if (openRow.value == id) openRow.value = null else onClick?.invoke() },
                ),
        ) { content() }
        PlanMenu(showsMenu, menu) { showsMenu = false }
    }
}

/** Rollt die Liste, geht die offene Zeile zu, wie in iOS. */
@Composable
fun CloseRowOnScroll(list: LazyListState, openRow: MutableState<String?>) {
    LaunchedEffect(list.isScrollInProgress) { if (list.isScrollInProgress) openRow.value = null }
}

/** Kleiner Knopf auf einer Karte: Kapsel in blasser Akzentfarbe. `label` ist der Text für die Sprachausgabe. */
@Composable
fun CapsuleButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, label: String = text) {
    val accent = MaterialTheme.colorScheme.primary
    Surface(
        onClick = onClick, shape = CircleShape, color = accent.copy(alpha = 0.15f), contentColor = accent.readable(),
        modifier = modifier.semantics { contentDescription = label },
    ) {
        Box(Modifier.heightIn(min = 34.dp).padding(horizontal = 14.dp, vertical = 6.dp), contentAlignment = Alignment.Center) {
            Text(
                text, Modifier.clearAndSetSemantics {}, style = DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold), textAlign = TextAlign.Center,
            )
        }
    }
}

/** Rückfrage mit einem Ja, das bei `destructive` rot ist. */
@Composable
fun ConfirmDialog(title: String, text: String, confirm: String, destructive: Boolean = false, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss, title = { Text(title) }, text = { Text(text) },
        confirmButton = {
            TextButton(onClick = { onDismiss(); onConfirm() }) {
                if (destructive) Text(confirm, color = DesignColor.over.readable()) else Text(confirm)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.shell_cancel)) } },
    )
}

/** Zeichen, Überschrift und Erklärung, wenn es noch nichts zu zeigen gibt. */
@Composable
fun EmptyNotice(symbol: String, title: String, text: String, modifier: Modifier = Modifier) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Column(
        modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(Icons2.of(symbol), null, Modifier.padding(bottom = 6.dp).size(48.dp), tint = grey)
        Text(title, style = DesignType.title2.copy(fontWeight = FontWeight.Bold), textAlign = TextAlign.Center)
        Text(text, style = DesignType.subheadline, color = grey, textAlign = TextAlign.Center)
    }
}

/** Eine leere Seite unter dem Schalter: Hinweis in der Mitte, darunter die Knöpfe. */
@Composable
fun EmptyPlanPage(header: @Composable () -> Unit, symbol: String, title: String, text: String, buttons: @Composable () -> Unit) {
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) { header() }
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = barSpace),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
        ) {
            EmptyNotice(symbol, title, text, Modifier.padding(horizontal = 16.dp))
            Box(Modifier.padding(top = 20.dp)) { buttons() }
        }
    }
}
