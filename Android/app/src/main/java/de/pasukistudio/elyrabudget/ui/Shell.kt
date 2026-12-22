package de.pasukistudio.elyrabudget.ui

import androidx.annotation.StringRes
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.rememberScrollableState
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.pasukistudio.elyrabudget.R
import java.time.YearMonth
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

// MARK: - Rahmen wie in der iOS-App: Kopf mit großem Titel, vier Tabs und daneben das Plus

/** Die Tabs der unteren Leiste. Das Plus daneben ist keiner: Es öffnet nur das Blatt „Erfassen“. */
enum class ShellTab(@StringRes val titleRes: Int, val symbol: String) {
    OVERVIEW(R.string.shell_overview, "house.fill"),
    TRANSACTIONS(R.string.shell_transactions, "list.bullet.rectangle"),
    BUDGETS(R.string.shell_budgets, "chart.pie.fill"),
    PLAN(R.string.shell_plan, "calendar.badge.clock"),
}

/** Wohin die Kartenköpfe der Übersicht führen. */
enum class OverviewTarget { BUDGETS, TRANSACTIONS, SAVINGS, FIXED_COSTS }

/** Der Platz, den Leiste und Systemleiste unten verdecken; rollende Inhalte lassen ihn am Ende frei. */
val barSpace: Dp
    @Composable get() = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding() + 88.dp

/** Runder Knopf der Kopfleiste: Kartenfarbe mit weichem Schatten. */
@Composable
fun RoundBarButton(description: String, onClick: () -> Unit, modifier: Modifier = Modifier, state: String? = null, content: @Composable () -> Unit) {
    Surface(
        onClick = onClick, shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainer, shadowElevation = 2.dp,
        modifier = modifier.size(44.dp).semantics { contentDescription = description; if (state != null) stateDescription = state },
    ) { Box(contentAlignment = Alignment.Center) { content() } }
}

/** Das Plus oben rechts. */
@Composable
fun PlusIcon() = Icon(Icons.Filled.Add, null, tint = MaterialTheme.colorScheme.primary)

// MARK: - Kopf einer Hauptseite

/**
 * Der Rahmen eines Tabs: links der Bereich, rechts Monat, Aktionen und Profil, darunter der große Titel mit dem Monat.
 * Beim Rollen verschwindet der große Titel, der kleine steht dann zwischen den Knöpfen. Ohne `month` gibt es weder
 * Monatsknopf noch Monatszeile.
 */
@Composable
fun RootScreen(
    title: String,
    areaMenu: @Composable () -> Unit,
    onSettings: () -> Unit,
    month: YearMonth? = null,
    onMonth: (YearMonth) -> Unit = {},
    actions: (@Composable () -> Unit)? = null,
    content: @Composable () -> Unit,
) {
    var shift by rememberSaveable { mutableFloatStateOf(0f) }
    var height by remember { mutableFloatStateOf(0f) }
    val connection = remember {
        object : NestedScrollConnection {
            private fun move(by: Float): Offset {
                val before = shift
                shift = (shift + by).coerceIn(-height, 0f)
                return Offset(0f, shift - before)
            }
            override fun onPreScroll(available: Offset, source: NestedScrollSource) = if (available.y < 0) move(available.y) else Offset.Zero
            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource) =
                if (available.y > 0) move(available.y) else Offset.Zero

            // Kein halber Titel nach dem Loslassen.
            override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
                if (shift < 0f && shift > -height) animate(shift, if (shift < -height / 2) -height else 0f) { value, _ -> shift = value }
                return Velocity.Zero
            }
        }
    }
    val collapsed = height > 0 && shift <= -height * 0.75f
    val accent = MaterialTheme.colorScheme.primary
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            areaMenu()
            val shown by animateFloatAsState(if (collapsed) 1f else 0f, label = "title")
            Column(
                Modifier.weight(1f).graphicsLayer { alpha = shown }.clearAndSetSemantics {}, horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                // Neben drei Knöpfen bliebe bei sehr großer Schrift nur ein abgeschnittener Rest.
                if (!isLargeType()) {
                    ShrinkingText(title, DesignType.headline, textAlign = TextAlign.Center)
                    if (month != null) ShrinkingText(monthTitle(month), DesignType.caption, color = grey, textAlign = TextAlign.Center)
                }
            }
            if (month != null) MonthButton(month, onMonth)
            actions?.invoke()
            RoundBarButton(stringResource(R.string.shell_profile), onSettings) { BarIcon("person.crop.circle") }
        }
        Column(
            Modifier.fillMaxWidth().clipToBounds().layout { measurable, constraints ->
                val block = measurable.measure(constraints)
                height = block.height.toFloat()
                val moved = shift.coerceIn(-height, 0f).roundToInt()
                layout(block.width, block.height + moved) { block.place(0, moved) }
            }.padding(start = 20.dp, end = 20.dp, top = 4.dp, bottom = 8.dp),
        ) {
            Text(title, Modifier.semantics { heading() }, style = DesignType.largeTitle.copy(fontWeight = FontWeight.Bold))
            if (month != null) Text(
                monthTitle(month), style = DesignType.title3.copy(fontWeight = FontWeight.SemiBold),
                color = if (month == YearMonth.now()) grey else accent.readable(),
            )
        }
        // Auch ein Inhalt, der selbst nicht rollt (leere Liste), holt den großen Titel zurück.
        Box(
            Modifier.weight(1f).fillMaxWidth().nestedScroll(connection).scrollable(rememberScrollableState { 0f }, Orientation.Vertical),
        ) { content() }
    }
}

/** Ein Zeichen in einem runden Knopf der Kopfleiste. */
@Composable
fun BarIcon(symbol: String) = Icon(Icons2.of(symbol), null, Modifier.size(24.dp), tint = MaterialTheme.colorScheme.primary)

/** Öffnet das Monatsraster. Der Punkt sagt: Es ist nicht der aktuelle Monat zu sehen. */
@Composable
private fun MonthButton(month: YearMonth, onMonth: (YearMonth) -> Unit) {
    var picking by rememberSaveable { mutableStateOf(false) }
    RoundBarButton(stringResource(R.string.shell_choose_month), { picking = true }, state = monthTitle(month)) {
        Box {
            BarIcon("calendar")
            if (month != YearMonth.now()) {
                Box(Modifier.align(Alignment.TopEnd).offset(x = 4.dp, y = (-3).dp).size(8.dp).background(MaterialTheme.colorScheme.primary, CircleShape))
            }
        }
    }
    if (picking) MonthGridSheet(month, onMonth) { picking = false }
}

/** Vorheriger Monat, Titel (öffnet die Auswahl), nächster Monat: nur noch im Budgetdetail. */
@Composable
fun MonthControl(month: YearMonth, onChange: (YearMonth) -> Unit, modifier: Modifier = Modifier) {
    var picking by remember { mutableStateOf(false) }
    val previousLabel = stringResource(R.string.shell_previous_month)
    val nextLabel = stringResource(R.string.shell_next_month)
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        Box(
            Modifier.size(32.dp).clip(CircleShape).clickable { onChange(month.minusMonths(1)) }.semantics { contentDescription = previousLabel },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, null) }
        Text(
            monthTitle(month), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1,
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(min = 120.dp).clickable { picking = true }.padding(vertical = 6.dp),
        )
        Box(
            Modifier.size(32.dp).clip(CircleShape).clickable { onChange(month.plusMonths(1)) }.semantics { contentDescription = nextLabel },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null) }
    }
    if (picking) MonthGridSheet(month, onChange) { picking = false }
}

// MARK: - Leiste unten

/** Vier Tabs in einer schwebenden Pille, rechts daneben abgesetzt das Plus. */
@Composable
fun FloatingTabBar(selected: ShellTab, onSelect: (ShellTab) -> Unit, onCapture: () -> Unit, modifier: Modifier = Modifier) {
    val scheme = MaterialTheme.colorScheme
    // Wie die Leiste des Systems wächst die Beschriftung kaum mit, sonst passten die Wörter nicht nebeneinander.
    val scale = LocalDensity.current.fontScale
    val labelSize = (11f * scale.coerceAtMost(1.15f) / scale).sp
    val captureLabel = stringResource(R.string.shell_capture)
    Row(modifier.widthIn(max = 520.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Surface(Modifier.weight(1f), shape = CircleShape, color = scheme.surfaceContainer, shadowElevation = 8.dp) {
            Row(Modifier.selectableGroup().padding(4.dp)) {
                for (tab in ShellTab.entries) {
                    val active = tab == selected
                    val tint = if (active) scheme.primary.readable() else scheme.onSurface
                    Column(
                        Modifier.weight(1f).heightIn(min = 56.dp).clip(CircleShape)
                            .background(if (active) scheme.surfaceVariant else Color.Transparent)
                            .selectable(active, role = Role.Tab) { onSelect(tab) },
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
                    ) {
                        Icon(Icons2.of(tab.symbol), null, Modifier.size(24.dp), tint = tint)
                        ShrinkingText(
                            stringResource(tab.titleRes), DesignType.caption2.copy(fontSize = labelSize, fontWeight = FontWeight.SemiBold),
                            Modifier.padding(horizontal = 4.dp), color = tint,
                        )
                    }
                }
            }
        }
        Surface(
            onClick = onCapture, shape = CircleShape, color = scheme.surfaceContainer, shadowElevation = 8.dp,
            modifier = Modifier.size(64.dp).semantics { contentDescription = captureLabel },
        ) { Box(contentAlignment = Alignment.Center) { Icon(Icons2.of("plus"), null, Modifier.size(28.dp), tint = scheme.onSurface) } }
    }
}

// MARK: - Blatt

/**
 * Ein Blatt von unten auf der Seitenfarbe. `full` füllt fast den ganzen Bildschirm, sonst ist es so hoch wie sein
 * Inhalt. `dismiss` im Inhalt schließt es mit der Bewegung nach unten.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AppSheet(onClose: () -> Unit, full: Boolean = false, handle: Boolean = false, content: @Composable ColumnScope.(dismiss: () -> Unit) -> Unit) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    ModalBottomSheet(
        onDismissRequest = onClose, sheetState = state, sheetMaxWidth = 640.dp,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp), containerColor = MaterialTheme.colorScheme.background,
        contentColor = MaterialTheme.colorScheme.onSurface,
        dragHandle = if (handle) { { BottomSheetDefaults.DragHandle() } } else null,
    ) {
        Column(if (full) Modifier.fillMaxWidth().fillMaxHeight(0.96f) else Modifier.fillMaxWidth()) {
            if (!handle) Spacer(Modifier.size(8.dp))
            content { scope.launch { state.hide() }.invokeOnCompletion { if (!state.isVisible) onClose() } }
        }
    }
}
