package de.pasukistudio.elyrabudget.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.localDate
import java.math.RoundingMode
import java.time.LocalDate
import java.time.YearMonth

// MARK: - Sparziel-Detail

@Composable
fun GoalDetailScreen(vm: AppViewModel, snapshot: Snapshot, goalId: String, onEdit: (Editor) -> Unit, onBack: () -> Unit) {
    val goal = snapshot.goal(goalId)
    if (goal == null) { onBack(); return }
    BackHandler(onBack = onBack)
    val pro by vm.isPro.collectAsState()
    val forecast = de.pasukistudio.elyrabudget.notify.SavingsForecast.calculate(goal, LocalDate.now(), bookedOccurrences = de.pasukistudio.elyrabudget.notify.SavingsForecast.bookedOccurrences(goal.id, snapshot.transactions))
    val hasTarget = goal.targetAmount != null && goal.targetAmount.signum() > 0
    val contributions = goal.contributions.sortedByDescending { it.bookedAt }
    var menu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
            BarPill(stringResource(R.string.shell_close), true, onBack, Modifier.align(Alignment.CenterStart))
            Text(goal.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
            Box(Modifier.align(Alignment.CenterEnd)) {
                RoundBarButton(stringResource(R.string.shell_more), { menu = true }) { Icon(Icons.Filled.MoreHoriz, null, tint = MaterialTheme.colorScheme.primary) }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.shell_deposit)) }, onClick = { menu = false; onEdit(Editor.Contribution(goal)) })
                    DropdownMenuItem(text = { Text(stringResource(R.string.shell_record_withdrawal)) }, onClick = { menu = false; onEdit(Editor.Contribution(goal, withdrawal = true)) })
                    DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, onClick = { menu = false; onEdit(Editor.Saving(goal, null)) })
                }
            }
        }
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(horizontal = 17.dp).padding(top = 18.dp, bottom = barSpace),
            verticalArrangement = Arrangement.spacedBy(26.dp),
        ) {
            FormSection(stringResource(R.string.shell_overview)) {
                FormRow(stringResource(R.string.shell_saved)) { Text(money(goal.saved), color = grey) }
                if (hasTarget) {
                    val target = goal.targetAmount!!
                    FormDivider()
                    FormRow(stringResource(R.string.shell_target_amount)) { Text(money(target), color = grey) }
                    if (goal.targetDate != null) {
                        FormDivider()
                        FormRow(stringResource(R.string.shell_target_date)) { Text(day(goal.targetDate), color = grey) }
                    }
                    FormDivider()
                    FormRow(stringResource(R.string.shell_remaining)) { Text(money((target - goal.saved).max(java.math.BigDecimal.ZERO)), color = grey) }
                    FormDivider()
                    androidx.compose.material3.LinearProgressIndicator(
                        progress = { goal.progress.toFloat().coerceIn(0f, 1f) },
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 18.dp),
                        color = if (goal.progress >= 1) Ios.green() else MaterialTheme.colorScheme.primary,
                        drawStopIndicator = {},
                    )
                } else {
                    FormDivider()
                    Text(stringResource(R.string.shell_free_reserve_no_target), Modifier.padding(17.dp), color = grey)
                }
            }
            FormSection(stringResource(R.string.shell_forecast)) {
                val content: @Composable () -> Unit = {
                    Column {
                        forecast.monthlyRate?.let { FormRow(stringResource(R.string.shell_monthly_savings)) { Text(money(it.setScale(2, RoundingMode.HALF_UP)), color = grey) } }
                        forecast.requiredMonthlyAmount?.takeIf { it.signum() > 0 }?.let { FormDivider(); FormRow(stringResource(R.string.shell_needed_by_target)) { Text(money(it.setScale(2, RoundingMode.HALF_UP)), color = grey) } }
                        forecast.estimatedCompletionDate?.let { FormDivider(); FormRow(stringResource(R.string.shell_expected_completion)) { Text(monthTitle(YearMonth.from(it)), color = grey) } }
                        forecast.explanation?.let {
                            Text(it, Modifier.padding(17.dp), style = MaterialTheme.typography.bodySmall, color = if (forecast.isOnTrack == false) Ios.orange() else grey)
                        }
                    }
                }
                if (pro) content() else ProTeaser(vm, stringResource(R.string.shell_when_reach_goal), stringResource(R.string.shell_pro_calculates), StatisticsTexts.FORECAST_FEATURE, Modifier.fillMaxWidth()) { content() }
            }
            FormSection(stringResource(R.string.shell_history)) {
                if (contributions.isEmpty()) {
                    Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(stringResource(R.string.shell_no_deposits_yet), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                        Text(firstContributionText(goal.isReserve), color = grey, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                    }
                }
                contributions.forEachIndexed { i, c ->
                    Row(Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(day(c.bookedAt.localDate()), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                            Text(
                                if (c.amount.signum() >= 0) (if (c.automatic) stringResource(R.string.shell_automatic_deposit) else stringResource(R.string.shell_manual_deposit)) else stringResource(R.string.shell_withdrawal),
                                style = MaterialTheme.typography.bodySmall, color = grey,
                            )
                            if (c.note.isNotBlank()) Text(c.note, style = MaterialTheme.typography.bodySmall, color = grey)
                        }
                        Text(money(c.amount), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    }
                    if (i < contributions.lastIndex) FormDivider()
                }
            }
        }
    }
}
