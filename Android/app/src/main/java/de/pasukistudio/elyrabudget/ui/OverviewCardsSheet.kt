package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DragHandle
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import de.pasukistudio.elyrabudget.AppSettings
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.data.OverviewCard
import de.pasukistudio.elyrabudget.data.OverviewCardLayout

internal val OverviewCard.titleRes: Int
    get() = when (this) {
        OverviewCard.STATUS -> R.string.overview_monthly_budget
        OverviewCard.FIXED_COSTS -> R.string.shell_fixed_costs
        OverviewCard.BUDGETS -> R.string.shell_budgets
        OverviewCard.DISTRIBUTION -> R.string.shell_spending_breakdown
        OverviewCard.RECENT -> R.string.overview_recent
        OverviewCard.SAVINGS -> R.string.shell_savings
        OverviewCard.STATISTICS -> R.string.overview_statistics
    }

internal val OverviewCard.symbol: String
    get() = when (this) {
        OverviewCard.STATUS -> "gauge.with.dots.needle.67percent"
        OverviewCard.FIXED_COSTS -> "calendar.badge.clock"
        OverviewCard.BUDGETS -> "chart.pie.fill"
        OverviewCard.DISTRIBUTION -> "chart.pie"
        OverviewCard.RECENT -> "list.bullet"
        OverviewCard.SAVINGS -> "banknote.fill"
        OverviewCard.STATISTICS -> "chart.xyaxis.line"
    }

/** Sortiert die Karten der Übersicht und blendet sie ein oder aus. Jede Änderung wirkt sofort. */
@Composable
fun OverviewCardsSheet(settings: AppSettings, onClose: () -> Unit) {
    // Eigener Stand, damit Reihenfolge und Fingerweg beim Ziehen im selben Bild ankommen.
    var layout by remember { mutableStateOf(settings.overviewCards.value) }
    fun change(new: OverviewCardLayout) {
        layout = new
        settings.setOverviewCards(new)
    }
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    AppSheet(onClose, handle = true) { dismiss ->
        SheetHeader(
            stringResource(R.string.overview_customize), onClose = null, onConfirm = dismiss, confirmTitle = stringResource(R.string.shell_done),
        )
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(stringResource(R.string.overview_drag_to_sort), Modifier.padding(horizontal = 16.dp), style = DesignType.footnote, color = grey)
            DesignCard(padding = 0.dp) { CardRows(layout, { layout }, ::change) }
            Text(stringResource(R.string.overview_cards_footer), Modifier.padding(horizontal = 16.dp), style = DesignType.footnote, color = grey)
            DesignButton(
                stringResource(R.string.overview_restore_default), { change(OverviewCardLayout.STANDARD) }, Modifier.fillMaxWidth().padding(top = 12.dp),
                symbol = "arrow.counterclockwise", enabled = layout != OverviewCardLayout.STANDARD,
            )
        }
    }
}

/** [current] liest den neuesten Stand: Die Geste läuft über mehrere Wechsel hinweg. */
@Composable
private fun CardRows(layout: OverviewCardLayout, current: () -> OverviewCardLayout, change: (OverviewCardLayout) -> Unit) {
    var dragged by remember { mutableStateOf<OverviewCard?>(null) }
    var way by remember { mutableFloatStateOf(0f) }
    val heights = remember { mutableMapOf<OverviewCard, Int>() }
    val haptics = LocalHapticFeedback.current

    fun drag(card: OverviewCard, by: Float) {
        way += by
        while (true) {
            val order = current().order
            val index = order.indexOf(card)
            val target = if (way > 0) index + 1 else index - 1
            // Über die halbe Nachbarzeile hinaus tauschen beide den Platz.
            val height = order.getOrNull(target)?.let { heights[it] } ?: return
            if (kotlin.math.abs(way) <= height / 2f) return
            way -= if (way > 0) height else -height
            change(current().moved(index, target))
            haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
        }
    }

    Column {
        layout.order.forEachIndexed { index, card ->
            key(card) {
                val lifted = dragged == card
                Surface(
                    color = MaterialTheme.colorScheme.surfaceContainer, shadowElevation = if (lifted) 6.dp else 0.dp,
                    modifier = Modifier.zIndex(if (lifted) 1f else 0f).graphicsLayer { translationY = if (dragged == card) way else 0f }
                        .onSizeChanged { heights[card] = it.height },
                ) {
                    Column {
                        CardRow(
                            card, layout.isVisible(card), onVisible = { change(current().withVisible(card, it)) },
                            onUp = if (index > 0) ({ change(current().moved(index, index - 1)) }) else null,
                            onDown = if (index < layout.order.lastIndex) ({ change(current().moved(index, index + 1)) }) else null,
                            handle = Modifier.pointerInput(card) {
                                detectVerticalDragGestures(
                                    onDragStart = { dragged = card; way = 0f },
                                    onDragEnd = { dragged = null }, onDragCancel = { dragged = null },
                                ) { event, amount -> event.consume(); drag(card, amount) }
                            },
                        )
                        if (index < layout.order.lastIndex) {
                            HorizontalDivider(Modifier.padding(start = 58.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                        }
                    }
                }
            }
        }
    }
}

/** Zeichen, Titel, Schalter und Griff. Die Sprachausgabe verschiebt über Aktionen statt über den Griff. */
@Composable
private fun CardRow(card: OverviewCard, visible: Boolean, onVisible: (Boolean) -> Unit, onUp: (() -> Unit)?, onDown: (() -> Unit)?, handle: Modifier) {
    val upLabel = stringResource(R.string.shell_move_up)
    val downLabel = stringResource(R.string.shell_move_down)
    Row(verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.weight(1f).heightIn(min = 54.dp).toggleable(visible, role = Role.Switch, onValueChange = onVisible)
                .semantics {
                    customActions = listOfNotNull(
                        onUp?.let { CustomAccessibilityAction(upLabel) { it(); true } }, onDown?.let { CustomAccessibilityAction(downLabel) { it(); true } },
                    )
                }.padding(start = 16.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            IconTile(card.symbol, MaterialTheme.colorScheme.primary, size = 30.dp)
            Text(
                stringResource(card.titleRes), Modifier.weight(1f).padding(vertical = 6.dp), style = DesignType.body,
                color = if (visible) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Switch(checked = visible, onCheckedChange = null)
        }
        Box(handle.size(width = 52.dp, height = 54.dp), contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.DragHandle, null, Modifier.size(24.dp), tint = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.3f))
        }
    }
}
