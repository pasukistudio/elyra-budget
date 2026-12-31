package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EventRepeat
import androidx.compose.material.icons.filled.NorthEast
import androidx.compose.material.icons.filled.Payments
import androidx.compose.material.icons.filled.PieChart
import androidx.compose.material.icons.filled.SouthWest
import androidx.compose.material.icons.outlined.EventRepeat
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth

private val Green = Color(0xFF2E9E5B)

/** Ohne gewählten Bereich zählen nur die in der gezeigten Währung, damit nie Währungen in einer Summe landen. */
private fun Snapshot.visibleHouseholds(selected: String?, currency: String) =
    households.filter { !it.isArchived && AreaScope.contains(it, selected, currency) }

private fun amountText(t: Tx): Pair<String, Color> {
    val text = (if (t.type == TransactionType.EXPENSE) "−" else "+") + money(t.amount.abs())
    return text to if (t.type == TransactionType.EXPENSE) Color.Unspecified else Green
}

// MARK: - Übersicht

@Composable
fun OverviewScreen(
    snapshot: Snapshot, repo: Repository, selected: String?, month: YearMonth,
    onMonth: (YearMonth) -> Unit, onEdit: (Editor) -> Unit, onOpenTab: (Int) -> Unit,
    name: String = "", reviewKey: String? = null, onReview: () -> Unit = {}, onDismissReview: () -> Unit = {},
) {
    val households = snapshot.visibleHouseholds(selected, LocalCurrency.current)
    val limit = households.fold(BigDecimal.ZERO) { sum, h -> sum + snapshot.effectiveMonthlyBudget(h, month) }
    val used = snapshot.used(selected, month).let { _ ->
        households.fold(BigDecimal.ZERO) { sum, h -> sum + snapshot.used(h.id, month) }
    }
    val available = limit - used
    val progress = if (limit.signum() > 0) (used.toDouble() / limit.toDouble()).coerceIn(0.0, 1.0) else 0.0
    val green = (households.singleOrNull()?.greenThreshold ?: 70) / 100.0
    val orange = (households.singleOrNull()?.orangeThreshold ?: 100) / 100.0
    val status = MonthlyBudgetStatus.resolve(used, limit, green, orange)
    val title = when (status) {
        MonthlyBudgetStatus.NO_LIMIT -> stringResource(R.string.shell_status_no_limit)
        MonthlyBudgetStatus.GREEN -> stringResource(R.string.shell_status_green)
        MonthlyBudgetStatus.ORANGE, MonthlyBudgetStatus.WARNING -> stringResource(R.string.shell_status_warning)
        MonthlyBudgetStatus.EXHAUSTED -> stringResource(R.string.shell_status_exhausted)
        MonthlyBudgetStatus.EXCEEDED -> stringResource(R.string.shell_status_exceeded)
    }
    val budgets = snapshot.budgets.filter { b -> !b.isArchived && households.any { it.id == b.householdId } }
        .map { it to snapshot.budgetUsage(it.id, month) }
        .sortedWith(compareByDescending<Pair<de.pasukistudio.elyrabudget.data.Budget, BigDecimal>> { (b, u) -> b.limit.signum() > 0 && u >= b.limit }
            .thenByDescending { (b, u) -> if (b.limit.signum() > 0) u.toDouble() / b.limit.toDouble() else 0.0 }
            .thenByDescending { it.second })
        .take(3)
    val pending = repo.pendingManualBookings(month.atEndOfMonth().coerceAtMost(LocalDate.now()))
        .filter { (c, _) -> households.any { it.id == c.householdId } }
    val recent = snapshot.transactions.filter { t -> households.any { it.id == t.householdId } && YearMonth.from(t.date) == month }.take(OverviewTexts.RECENT_COUNT)
    val allGoals = snapshot.goals.filter { g -> !g.isArchived && households.any { it.id == g.householdId } }
    val goals = allGoals.sortedWith(compareBy({ it.targetDate == null }, { it.targetDate }, { it.progress })).take(3)
    val booked = snapshot.transactions.mapNotNull { if (it.fixedCostId != null && it.fixedCostOccurrence != null) it.fixedCostId to it.fixedCostOccurrence else null }.toSet()
    val upcoming = de.pasukistudio.elyrabudget.data.upcomingFixedCosts(
        snapshot.fixedCosts.filter { c -> households.any { it.id == c.householdId } }, booked, month,
        transactions = snapshot.transactions,
    )

    LazyColumn(Modifier.fillMaxSize()) {
        item { Greeting(name) }
        if (reviewKey != null) item {
            Card(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), radius = 16.dp, padding = 14.dp, onClick = onReview) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons2.of("sparkles"), null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
                    Text(stringResource(R.string.shell_review_card), Modifier.weight(1f).padding(start = 10.dp))
                    IconButton(onClick = onDismissReview, modifier = Modifier.size(28.dp)) {
                        Icon(Icons.Filled.Clear, stringResource(R.string.shell_hide_hint), modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
        item {
            val tone = Ios.status(status)
            val single = households.singleOrNull()
            val pager = androidx.compose.foundation.pager.rememberPagerState { 2 }
            val spend = snapshot.budgets.filter { b -> !b.isArchived && households.any { it.id == b.householdId } }
                .map { Triple(it.name, snapshot.budgetUsage(it.id, month), hex(it.colorHex)) }
                .filter { it.second.signum() > 0 }.sortedByDescending { it.second }
            val slices = (if (spend.size > 4) spend.take(3) + Triple(stringResource(R.string.shell_other), spend.drop(3).fold(BigDecimal.ZERO) { a, t -> a + t.second }, Color.Gray) else spend)
                .map { Slice(it.first, it.second.toDouble(), it.third) }
            Column(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                androidx.compose.foundation.pager.HorizontalPager(pager, Modifier.fillMaxWidth().height(if (limit.signum() > 0) 260.dp else 292.dp)) { page ->
                    Card(Modifier.fillMaxSize(), radius = 24.dp, padding = 20.dp, outline = true) {
                        if (page == 0) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Filled.BarChart, null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(20.dp))
                                Text(stringResource(R.string.shell_budget_status), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f).padding(start = 8.dp))
                                single?.let {
                                    androidx.compose.material3.FilledTonalButton(
                                        onClick = { onEdit(Editor.Area(it, month)) },
                                        colors = androidx.compose.material3.ButtonDefaults.filledTonalButtonColors(
                                            containerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.15f), contentColor = MaterialTheme.colorScheme.primary,
                                        ),
                                        contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 12.dp, vertical = 0.dp),
                                        modifier = Modifier.height(32.dp),
                                    ) {
                                        Icon(Icons.Filled.Edit, null, modifier = Modifier.size(12.dp))
                                        Text(if (limit.signum() > 0) stringResource(R.string.shell_adjust) else stringResource(R.string.shell_set_limit), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 4.dp))
                                    }
                                }
                            }
                            Text(single?.name ?: stringResource(R.string.shell_all_areas), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp))
                            Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(title, style = MaterialTheme.typography.titleSmall, color = tone, fontWeight = FontWeight.SemiBold)
                                    val headline = OverviewTexts.headline(limit, available, used)
                                    Text(
                                        money(headline.first), fontSize = 34.sp, fontWeight = FontWeight.Bold,
                                        maxLines = 1,
                                    )
                                    Text(
                                        headline.second,
                                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                                Gauge(progress, tone, label = stringResource(R.string.shell_percent_gauge, (progress * 100).toInt()))
                            }
                            if (limit.signum() <= 0) {
                                Text(stringResource(R.string.shell_no_monthly_budget), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 8.dp))
                            }
                            androidx.compose.foundation.layout.Spacer(Modifier.padding(top = 10.dp))
                            Bar(progress, tone, height = 4.dp)
                            androidx.compose.foundation.layout.Spacer(Modifier.padding(top = 12.dp))
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                Column { Text(stringResource(R.string.shell_total), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant); Text(money(limit), style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold) }
                                Column(horizontalAlignment = Alignment.End) { Text(stringResource(R.string.shell_used), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant); Text(money(used), style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold) }
                            }
                        } else {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Filled.PieChart, null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(20.dp))
                                Text(stringResource(R.string.shell_spending_breakdown), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 8.dp))
                            }
                            if (slices.isEmpty()) {
                                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                    Text(stringResource(R.string.shell_no_budget_expenses), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                                }
                            } else {
                                Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                                    Donut(slices, 128.dp)
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                                        slices.forEach { sl ->
                                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                                                Box(Modifier.size(8.dp).background(sl.color, androidx.compose.foundation.shape.CircleShape))
                                                Text(sl.label, style = MaterialTheme.typography.bodySmall, maxLines = 1, modifier = Modifier.weight(1f))
                                                Text(money(BigDecimal.valueOf(sl.value)), style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.SemiBold)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { PageDots(2, pager.currentPage, tone) }
            }
        }
        item {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
                OverviewCard(stringResource(R.string.shell_transactions), Icons.Filled.CalendarMonth) {
                    if (recent.isEmpty()) OverviewEmpty(stringResource(R.string.shell_no_transactions_month))
                    for (t in recent) {
                        val expense = t.type == TransactionType.EXPENSE
                        val tone = if (expense) Ios.red() else Ios.green()
                        Row(
                            Modifier.fillMaxWidth().clickable { onEdit(Editor.Transaction(t, null)) }.padding(vertical = 3.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Icon(if (expense) Icons.Filled.NorthEast else Icons.Filled.SouthWest, null, tint = tone, modifier = Modifier.size(24.dp).padding(2.dp))
                            Text(t.title, style = MaterialTheme.typography.bodyMedium, maxLines = 1, modifier = Modifier.weight(1f))
                            Text(amountText(t).first, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = tone)
                        }
                    }
                }
                OverviewCard(stringResource(R.string.shell_budgets), Icons.Filled.BarChart) {
                    if (budgets.isEmpty()) OverviewEmpty(stringResource(R.string.shell_no_budgets_created))
                    for ((budget, usage) in budgets) {
                        val within = budget.limit.signum() <= 0 || usage <= budget.limit
                        val accent = hex(budget.colorHex)
                        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                IconBadge(budget.iconName, budget.colorHex, 46)
                                Text(budget.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.weight(1f))
                                Text(money(usage), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                            }
                            if (budget.limit.signum() > 0) {
                                Bar(usage.toDouble() / budget.limit.toDouble(), if (within) accent else Ios.red(), height = 4.dp)
                                Text(
                                    if (within) stringResource(R.string.shell_available_amount, money(budget.limit - usage)) else stringResource(R.string.shell_over_limit_amount, money(usage - budget.limit)),
                                    style = MaterialTheme.typography.bodySmall, color = if (within) MaterialTheme.colorScheme.onSurfaceVariant else Ios.red(),
                                )
                            } else {
                                Text(stringResource(R.string.shell_no_limit), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
                OverviewCard(stringResource(R.string.shell_upcoming_fixed), Icons.Filled.EventRepeat) {
                    if (upcoming.isEmpty()) OverviewEmpty(stringResource(R.string.shell_no_fixed_month))
                    for ((cost, due) in upcoming) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Icon(Icons.Outlined.EventRepeat, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(24.dp))
                            Column(Modifier.weight(1f)) {
                                Text(cost.title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                                Text(shortDay(due), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            Text(money(cost.amount), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
                OverviewCard(stringResource(R.string.shell_savings), Icons.Filled.Payments) {
                    if (allGoals.isEmpty()) OverviewEmpty(stringResource(R.string.shell_no_goals_or_reserves))
                    else {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(stringResource(R.string.shell_saved), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(money(allGoals.fold(BigDecimal.ZERO) { sum, g -> sum + g.saved(month.atEndOfMonth()) }), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                        }
                        for (goal in goals) {
                            Row(
                                Modifier.fillMaxWidth().clickable { onEdit(Editor.Contribution(goal)) },
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                IconBadge(goal.iconName, goal.colorHex, 32)
                                Column(Modifier.weight(1f)) {
                                    Text(goal.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                                    Text(
                                        goal.targetAmount?.let { stringResource(R.string.shell_of_amount, money(it)) } ?: stringResource(R.string.shell_free_reserve),
                                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                                if (goal.targetAmount != null) Ring(goal.progress, hex(goal.colorHex), label = "${(goal.progress.coerceIn(0.0, 1.0) * 100).toInt()}%")
                                else Text(money(goal.saved), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }
            }
        }
        item { androidx.compose.foundation.layout.Spacer(Modifier.padding(40.dp)) }
    }
}

/** Begrüßung nach Tageszeit mit dem Vornamen und dem heutigen Datum, wie in der iOS-App. */
@Composable
private fun Greeting(fullName: String) {
    val first = fullName.trim().split(" ").firstOrNull().orEmpty()
    val hour = java.time.LocalTime.now().hour
    val period = greetingPeriod(hour)
    val today = LocalDate.now()
    Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp), verticalAlignment = Alignment.Top) {
        Column(Modifier.weight(1f)) {
            if (first.isEmpty()) Text(period, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            else {
                Text("$period,", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(first, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, maxLines = 1)
            }
        }
        Column(horizontalAlignment = Alignment.End) {
            Text(Texts.formatter(R.string.shell_fmt_weekday).format(today), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(Texts.formatter(R.string.shell_fmt_greeting_date).format(today), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
        }
    }
}
