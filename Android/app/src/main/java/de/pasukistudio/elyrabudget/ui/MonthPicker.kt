package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.time.LocalDate
import java.time.YearMonth
import kotlin.math.abs

// MARK: - Regeln

/** Wann ein Wischen den Monat (oder das Jahr) wechselt: deutlich seitwärts, wie `MonthSwipe` auf iOS. */
internal object MonthSwipe {
    /** Mindestweg in dp. */
    const val MINIMUM_DISTANCE = 80f

    /** -1 für den Monat davor, 1 für den nächsten, null für keinen Wechsel. Wege in dp. */
    fun offset(dx: Float, dy: Float): Int? =
        if (abs(dx) < MINIMUM_DISTANCE || abs(dx) <= 2 * abs(dy)) null else if (dx > 0) -1 else 1
}

/** Der gezeigte Monat und, wenn gewählt, ein einzelner Tag darin. Der Tag liegt immer in diesem Monat. */
data class ShownPeriod(val month: YearMonth, val day: LocalDate? = null) {
    /** Ein anderer Monat hebt den gewählten Tag auf. */
    fun withMonth(month: YearMonth) = ShownPeriod(month, day?.takeIf { YearMonth.from(it) == month })

    /** Ein Tag in einem anderen Monat zieht den Monat nach; ohne Tag bleibt der Monat. */
    fun withDay(day: LocalDate?) = ShownPeriod(day?.let(YearMonth::from) ?: month, day)
}

internal object MonthChoices {
    /** Zehn Jahre zurück und voraus. */
    fun years(now: YearMonth): IntRange = (now.year - 10)..(now.year + 10)

    /** Die Monate der Leiste: zwei vor dem gewählten, einer danach. */
    fun strip(month: YearMonth): List<YearMonth> = (-2L..1L).map(month::plusMonths)
}

/** Meldet ein deutliches Wischen nach links oder rechts; senkrechtes Rollen darunter bleibt unberührt. */
@Composable
internal fun Modifier.monthSwipe(onStep: (Int) -> Unit): Modifier {
    val step by rememberUpdatedState(onStep)
    return pointerInput(Unit) {
        var way = Offset.Zero
        detectHorizontalDragGestures(
            onDragStart = { way = Offset.Zero },
            onDragEnd = { MonthSwipe.offset(way.x.toDp().value, way.y.toDp().value)?.let { step(it) } },
        ) { change, _ -> way += change.positionChange() }
    }
}

// MARK: - Monatsraster

/** „Monat wählen“ als Blatt: die zwölf Monate eines Jahres, Pfeile und Wischen für andere Jahre. */
@Composable
fun MonthGridSheet(month: YearMonth, onPick: (YearMonth) -> Unit, onClose: () -> Unit) {
    AppSheet(onClose, handle = true) { dismiss ->
        SheetHeader(stringResource(R.string.shell_choose_month), dismiss, closeTitle = stringResource(R.string.shell_close))
        MonthGrid(month) { onPick(it); dismiss() }
    }
}

@Composable
private fun MonthGrid(month: YearMonth, onPick: (YearMonth) -> Unit) {
    val now = YearMonth.now()
    val years = MonthChoices.years(now)
    var year by rememberSaveable { mutableIntStateOf(month.year) }
    fun turn(offset: Int) { if (year + offset in years) year += offset }
    val accent = MaterialTheme.colorScheme.primary
    val columns = if (isLargeType()) 2 else 3
    Column(
        Modifier.fillMaxWidth().monthSwipe(::turn).verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            StepButton("chevron.left", stringResource(R.string.shell_previous_year), year - 1 in years) { turn(-1) }
            Text(
                year.toString(), Modifier.weight(1f).semantics { heading() },
                style = DesignType.title3.mono.copy(fontWeight = FontWeight.Bold), textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            )
            StepButton("chevron.right", stringResource(R.string.shell_next_year), year + 1 in years) { turn(1) }
        }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (row in (1..12).chunked(columns)) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (number in row) MonthCell(YearMonth.of(year, number), month, now, Modifier.weight(1f), onPick)
                }
            }
        }
        Box(
            Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(CircleShape).background(accent.copy(alpha = 0.14f))
                .clickable(role = Role.Button) { onPick(now) }.padding(horizontal = 16.dp, vertical = 8.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(stringResource(R.string.shell_current_month), style = DesignType.body.copy(fontWeight = FontWeight.SemiBold), color = accent.readable())
        }
    }
}

@Composable
private fun MonthCell(target: YearMonth, chosen: YearMonth, now: YearMonth, modifier: Modifier, onPick: (YearMonth) -> Unit) {
    val accent = MaterialTheme.colorScheme.primary
    val selected = target == chosen
    val shape = RoundedCornerShape(14.dp)
    val spoken = monthTitle(target)
    Box(
        modifier.heightIn(min = 48.dp).clip(shape).background(if (selected) accent else MaterialTheme.colorScheme.surfaceContainer)
            .let { if (target == now && !selected) it.border(2.dp, accent, shape) else it }
            .selectable(selected, role = Role.Button) { onPick(target) }
            .semantics(mergeDescendants = true) { contentDescription = spoken }.padding(horizontal = 4.dp),
        contentAlignment = Alignment.Center,
    ) {
        ShrinkingText(
            Texts.formatter(R.string.shell_fmt_month_short).format(target), DesignType.body.copy(fontWeight = FontWeight.SemiBold),
            color = if (selected) accent.onColor else MaterialTheme.colorScheme.onSurface,
        )
    }
}

@Composable
private fun StepButton(symbol: String, title: String, enabled: Boolean = true, onClick: () -> Unit) {
    Box(
        Modifier.size(48.dp).clip(CircleShape).clickable(enabled = enabled, role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(Icons2.of(symbol), title, Modifier.size(26.dp), tint = MaterialTheme.colorScheme.primary.copy(alpha = if (enabled) 1f else 0.3f))
    }
}

// MARK: - Monatsleiste

/** Die Monate um den gewählten; alle anderen über den Knopf am Ende. Bei sehr großer Schrift Pfeile statt Leiste. */
@Composable
fun MonthStrip(month: YearMonth, onChange: (YearMonth) -> Unit, modifier: Modifier = Modifier) {
    var picking by remember { mutableStateOf(false) }
    val haptics = LocalHapticFeedback.current
    fun choose(target: YearMonth) {
        if (target != month) haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
        onChange(target)
    }
    val pickLabel = stringResource(R.string.shell_choose_month)
    if (isLargeType()) {
        val spoken = monthTitle(month)
        Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            StepButton("chevron.left", stringResource(R.string.shell_previous_month)) { choose(month.minusMonths(1)) }
            Box(
                Modifier.weight(1f).heightIn(min = 48.dp).clickable(role = Role.Button) { picking = true }
                    .semantics(mergeDescendants = true) { contentDescription = pickLabel; stateDescription = spoken },
                contentAlignment = Alignment.Center,
            ) { ShrinkingText(Texts.formatter(R.string.shell_fmt_month_short_year).format(month), DesignType.headline) }
            StepButton("chevron.right", stringResource(R.string.shell_next_month)) { choose(month.plusMonths(1)) }
        }
    } else {
        Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            for (target in MonthChoices.strip(month)) StripCell(target, target == month, Modifier.weight(1f)) { choose(target) }
            Box(
                Modifier.size(48.dp).clip(CircleShape).clickable(role = Role.Button) { picking = true }, contentAlignment = Alignment.Center,
            ) { Icon(Icons2.of("chevron.down"), pickLabel, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
    }
    if (picking) MonthGridSheet(month, ::choose) { picking = false }
}

@Composable
private fun StripCell(target: YearMonth, selected: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val accent = MaterialTheme.colorScheme.primary
    val color = if (selected) accent.onColor else MaterialTheme.colorScheme.onSurface
    val spoken = monthTitle(target)
    Column(
        modifier.heightIn(min = 52.dp).clip(RoundedCornerShape(16.dp)).background(if (selected) accent else Color.Transparent)
            .selectable(selected, role = Role.Button, onClick = onClick)
            .semantics(mergeDescendants = true) { contentDescription = spoken }.padding(vertical = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
    ) {
        ShrinkingText(Texts.formatter(R.string.shell_fmt_month_short).format(target), DesignType.callout.copy(fontWeight = FontWeight.SemiBold), color = color)
        if (target.year != YearMonth.now().year) Text(target.year.toString(), style = DesignType.caption2, color = color, maxLines = 1)
    }
}
