package de.pasukistudio.elyrabudget.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Contribution
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.SavingsFigures
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.localDate
import de.pasukistudio.elyrabudget.notify.SavingsForecast
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.LocalDate
import java.time.YearMonth

// MARK: - Sparziel-Detail

/** Ring, Ein- und Auszahlen, Prognose und Verlauf, wie `SavingsGoalDetailView` in iOS. */
@Composable
fun GoalDetailScreen(vm: AppViewModel, snapshot: Snapshot, goalId: String, onEdit: (Editor) -> Unit, onBack: () -> Unit) {
    val goal = snapshot.goal(goalId)
    if (goal == null) { onBack(); return }
    BackHandler(onBack = onBack)
    val pro by vm.isPro.collectAsState()
    val entries = goal.contributions.sortedByDescending { it.bookedAt }
    val points = SavingsFigures.history(goal, YearMonth.now())
    var menu by remember { mutableStateOf(false) }
    var archiving by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    if (archiving) ArchiveGoalDialog(goal, { archiving = false }) { vm.repo.archiveGoal(goal.id, true); onBack() }
    if (deleting) DeleteGoalDialog(goal, { deleting = false }) { onBack(); vm.repo.deleteGoal(goal.id) }
    val deposit = { onEdit(Editor.Contribution(goal)) }
    val withdraw = { onEdit(Editor.Contribution(goal, withdrawal = true)) }
    val actions = listOf(
        PlanAction(stringResource(R.string.shell_deposit), "plus", run = deposit),
        PlanAction(stringResource(R.string.shell_record_withdrawal), "arrow.up.right", run = withdraw),
        PlanAction(stringResource(R.string.shell_edit), "pencil") { onEdit(Editor.Saving(goal, null)) },
        PlanAction(stringResource(R.string.shell_archive_action), "archivebox") { archiving = true },
        PlanAction(stringResource(R.string.shell_delete), "trash", destructive = true) { deleting = true },
    )
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            RoundBarButton(stringResource(R.string.shell_back), onBack) { BarIcon("chevron.backward") }
            ShrinkingText(goal.name, DesignType.headline, Modifier.weight(1f).semantics { heading() }, textAlign = TextAlign.Center)
            Box {
                RoundBarButton(stringResource(R.string.plan_actions), { menu = true }) { BarIcon("ellipsis") }
                PlanMenu(menu, actions) { menu = false }
            }
        }
        // Die Einträge sind eigene Zeilen: Ein täglicher Sparplan hat schnell tausend davon.
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = barSpace)) {
            item(key = "balance") { BalanceCard(goal) }
            item(key = "actions") {
                AdaptiveStack(Modifier.designContentWidth().padding(vertical = 14.dp)) {
                    DesignButton(stringResource(R.string.shell_deposit), deposit, Modifier.fill(), symbol = "plus", prominent = true)
                    DesignButton(stringResource(R.string.plan_withdraw), withdraw, Modifier.fill(), symbol = "arrow.up.right")
                }
            }
            item(key = "forecast") { ForecastCard(vm, goal, snapshot, pro) }
            item(key = "history") {
                Surface(
                    Modifier.padding(top = 14.dp).designContentWidth(), color = MaterialTheme.colorScheme.surfaceContainer,
                    shape = if (entries.isEmpty()) RoundedCornerShape(24.dp) else RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
                ) {
                    Column(
                        Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = if (entries.isEmpty()) 24.dp else 6.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Text(stringResource(R.string.shell_history), Modifier.semantics { heading() }, style = DesignType.headline)
                        if (entries.isEmpty()) EmptyNotice("tray", stringResource(R.string.shell_no_deposits_yet), firstContributionText(goal.isReserve))
                        else if (points.size > 1) SavingsChart(points)
                    }
                }
            }
            itemsIndexed(entries, key = { _, entry -> entry.id }) { index, entry ->
                val last = index == entries.lastIndex
                Surface(
                    Modifier.designContentWidth(), color = MaterialTheme.colorScheme.surfaceContainer,
                    shape = if (last) RoundedCornerShape(bottomStart = 24.dp, bottomEnd = 24.dp) else RoundedCornerShape(0.dp),
                ) { EntryRow(entry, Modifier.padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = if (last) 16.dp else 6.dp)) }
            }
        }
    }
}

@Composable
private fun BalanceCard(goal: Goal) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val saved = goal.saved
    val target = goal.targetAmount?.takeIf { it.signum() > 0 }
    val side = (200.dp * LocalDensity.current.fontScale).coerceAtMost(260.dp)
    DesignCard {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            ProgressRing(
                if (target != null) goal.progress else 1.0, DesignColor.saving, Modifier.size(side).semantics(mergeDescendants = true) {}, lineWidth = 16.dp,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    ShrinkingText(money(saved), DesignType.title2.copy(fontWeight = FontWeight.Bold).mono)
                    ShrinkingText(
                        if (target != null) stringResource(R.string.shell_goal_of_target, money(target)) else stringResource(R.string.plan_saved),
                        DesignType.caption, color = grey,
                    )
                }
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                @Composable
                fun line(text: String) = Text(text, style = DesignType.subheadline, color = grey, textAlign = TextAlign.Center)
                if (target == null) line(stringResource(R.string.shell_free_reserve_no_target))
                else {
                    line(
                        if (saved >= target) stringResource(R.string.system_forecast_reached)
                        else stringResource(R.string.plan_to_go, money(target - saved)),
                    )
                    if (goal.targetDate != null) line(stringResource(R.string.shell_goal_by, day(goal.targetDate)))
                }
            }
        }
    }
}

@Composable
private fun ForecastCard(vm: AppViewModel, goal: Goal, snapshot: Snapshot, pro: Boolean) {
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            CardHeader(stringResource(R.string.shell_forecast), "sparkles", MaterialTheme.colorScheme.primary, detail = if (pro) null else "PRO")
            if (pro) {
                Forecast(SavingsForecast.calculate(goal, LocalDate.now(), bookedOccurrences = SavingsForecast.bookedOccurrences(goal.id, snapshot.transactions)))
            } else ProTeaser(
                vm, stringResource(R.string.shell_when_reach_goal), stringResource(R.string.shell_pro_calculates), StatisticsTexts.FORECAST_FEATURE,
                Modifier.fillMaxWidth(),
            ) {
                // Nur Platzhalter: Hinter dem Schleier steht nichts Echtes.
                Column(Modifier.fillMaxWidth().heightIn(min = 180.dp), verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically)) {
                    ForecastLine(stringResource(R.string.shell_monthly_savings), money(BigDecimal.ZERO))
                    ForecastLine(stringResource(R.string.shell_needed_by_target), money(BigDecimal.ZERO))
                    ForecastLine(stringResource(R.string.shell_expected_completion), stringResource(R.string.plan_month_placeholder))
                    ForecastLine(stringResource(R.string.plan_outlook), stringResource(R.string.plan_on_track))
                }
            }
        }
    }
}

@Composable
private fun Forecast(forecast: SavingsForecast) {
    fun rounded(value: BigDecimal) = money(value.setScale(2, RoundingMode.HALF_UP))
    forecast.monthlyRate?.let { ForecastLine(stringResource(R.string.shell_monthly_savings), rounded(it)) }
    forecast.requiredMonthlyAmount?.takeIf { it.signum() > 0 }?.let { ForecastLine(stringResource(R.string.shell_needed_by_target), rounded(it)) }
    forecast.estimatedCompletionDate?.let { ForecastLine(stringResource(R.string.shell_expected_completion), monthTitle(YearMonth.from(it))) }
    forecast.explanation?.let {
        val late = forecast.isOnTrack == false
        val color = if (late) DesignColor.warn.readable() else MaterialTheme.colorScheme.onSurfaceVariant
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons2.of(if (late) "exclamationmark.triangle" else "info.circle"), null, Modifier.size(18.dp), tint = color)
            Text(it, style = DesignType.footnote, color = color)
        }
    }
}

@Composable
private fun ForecastLine(title: String, value: String) {
    AdaptiveStack(Modifier.semantics(mergeDescendants = true) {}, spacing = 2.dp) {
        Text(title, Modifier.fill(), style = DesignType.subheadline, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = DesignType.subheadline.mono)
    }
}

/** Das Vorzeichen trennt Ein- und Auszahlung; dass eine Einzahlung von selbst lief, sagt es nicht. */
@Composable
private fun EntryRow(entry: Contribution, modifier: Modifier = Modifier) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    AdaptiveStack(modifier.semantics(mergeDescendants = true) {}, spacing = 8.dp) {
        Column(Modifier.fill(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(Texts.formatter(R.string.shell_fmt_date_long_year).format(entry.bookedAt.localDate()), style = DesignType.subheadline, color = grey)
            if (entry.automatic && entry.amount.signum() >= 0) Text(stringResource(R.string.shell_automatic_deposit), style = DesignType.caption, color = grey)
            if (entry.note.isNotBlank()) Text(entry.note, style = DesignType.caption, color = grey)
        }
        ShrinkingText(signedMoney(entry.amount), DesignType.subheadline.mono)
    }
}

/** Mit Plus vor Einzahlungen. */
internal fun signedMoney(value: BigDecimal): String = (if (value.signum() > 0) "+" else "") + money(value)

/** Der Sparstand je Monatsende als Linie über einer verblassenden Fläche. */
@Composable
private fun SavingsChart(points: List<SavingsFigures.Point>) {
    val measurer = rememberTextMeasurer()
    val color = DesignColor.saving
    val style = DesignType.caption2.copy(color = MaterialTheme.colorScheme.onSurfaceVariant)
    val grid = MaterialTheme.colorScheme.outlineVariant
    // Die Beschriftung wächst mit, verdrängt das Diagramm aber nicht.
    val system = LocalDensity.current
    val density = Density(system.density, system.fontScale.coerceAtMost(1.6f))
    val values = points.map { it.total.toDouble() }
    val ticks = axisTicks(values, steps = 3)
    val months = Texts.formatter(R.string.shell_fmt_month_short)
    val description = points.joinToString { "${monthTitle(it.month)}: ${money(it.total)}" }
    Canvas(Modifier.fillMaxWidth().height(140.dp).clearAndSetSemantics { contentDescription = description }) {
        val amounts = ticks.map { measurer.measure(axisAmount(it), style, density = density) }
        val labels = points.map { measurer.measure(months.format(it.month), style, density = density) }
        val right = size.width - amounts.maxOf { it.size.width } - 6.dp.toPx()
        val top = amounts.first().size.height / 2f
        val bottom = size.height - labels.maxOf { it.size.height } - 6.dp.toPx()
        if (right <= 0f || bottom <= top) return@Canvas
        val column = right / points.size
        fun x(index: Int) = column * (index + 0.5f)
        fun y(value: Double) = (bottom - (value - ticks.first()) / (ticks.last() - ticks.first()) * (bottom - top)).toFloat()
        ticks.forEachIndexed { index, tick ->
            drawLine(grid, Offset(0f, y(tick)), Offset(right, y(tick)), 0.5.dp.toPx())
            drawText(amounts[index], topLeft = Offset(right + 6.dp.toPx(), y(tick) - amounts[index].size.height / 2f))
        }
        val line = Path().apply { values.forEachIndexed { index, value -> if (index == 0) moveTo(x(0), y(value)) else lineTo(x(index), y(value)) } }
        val area = Path().apply { addPath(line); lineTo(x(values.lastIndex), y(0.0)); lineTo(x(0), y(0.0)); close() }
        drawPath(area, Brush.verticalGradient(listOf(color.copy(alpha = 0.35f), Color.Transparent), minOf(y(values.max()), y(0.0)), bottom))
        drawPath(line, color, style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        labels.forEachIndexed { index, label -> drawText(label, topLeft = Offset(x(index) - label.size.width / 2f, size.height - label.size.height)) }
    }
}
