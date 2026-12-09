package de.pasukistudio.elyrabudget.ui

import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts

import androidx.compose.ui.draw.alpha
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.outlined.FilterAlt
import androidx.compose.material.icons.filled.FilterAlt
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.EventRepeat
import androidx.compose.material.icons.filled.NorthEast
import androidx.compose.material.icons.filled.Payments
import androidx.compose.material.icons.filled.PieChart
import androidx.compose.material.icons.filled.SouthWest
import androidx.compose.material.icons.outlined.EventRepeat
import androidx.compose.ui.unit.sp
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.plannedPayments
import de.pasukistudio.elyrabudget.data.InstallmentText
import de.pasukistudio.elyrabudget.data.InstallmentSchedule
import de.pasukistudio.elyrabudget.data.monthlyAmount
import de.pasukistudio.elyrabudget.data.nextOpenDue
import de.pasukistudio.elyrabudget.data.yearlyAmount
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.TransactionType
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth

private val Red = Color(0xFFE5483D)
private val Green = Color(0xFF2E9E5B)

@Composable
fun MonthSwitcher(month: YearMonth, onChange: (YearMonth) -> Unit) {
    var picking by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
        IconButton(onClick = { onChange(month.minusMonths(1)) }) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, stringResource(R.string.shell_previous_month)) }
        Text(monthTitle(month), style = MaterialTheme.typography.titleMedium, modifier = Modifier.clickable { picking = true }.padding(8.dp))
        IconButton(onClick = { onChange(month.plusMonths(1)) }) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, stringResource(R.string.shell_next_month)) }
    }
    if (picking) MonthPickerDialog(month, onPick = { onChange(it); picking = false }, onClose = { picking = false })
}

@Composable
internal fun MonthPickerDialog(month: YearMonth, onPick: (YearMonth) -> Unit, onClose: () -> Unit) {
    var year by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(month.year) }
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onClose,
        title = {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                IconButton(onClick = { year-- }) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, stringResource(R.string.shell_previous_year)) }
                Text("$year")
                IconButton(onClick = { year++ }) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, stringResource(R.string.shell_next_year)) }
            }
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                for (row in 0 until 4) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        for (col in 0 until 3) {
                            val target = YearMonth.of(year, row * 3 + col + 1)
                            val label = Texts.formatter(R.string.shell_fmt_month_short).format(target)
                            androidx.compose.material3.FilterChip(
                                selected = target == month, onClick = { onPick(target) },
                                label = { Text(label, modifier = Modifier.fillMaxWidth(), textAlign = androidx.compose.ui.text.style.TextAlign.Center) },
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = { onPick(YearMonth.now()) }) { Text(stringResource(R.string.shell_today)) } },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.shell_cancel)) } },
    )
}

/** Ohne gewählten Bereich zählen nur die in der gezeigten Währung, damit nie Währungen in einer Summe landen. */
private fun Snapshot.visibleHouseholds(selected: String?, currency: String) =
    households.filter { !it.isArchived && AreaScope.contains(it, selected, currency) }

fun Snapshot.householdName(id: String) = household(id)?.name.orEmpty()

private fun amountText(t: Tx): Pair<String, Color> {
    val text = (if (t.type == TransactionType.EXPENSE) "−" else "+") + money(t.amount.abs())
    return text to if (t.type == TransactionType.EXPENSE) Color.Unspecified else Green
}

private fun Snapshot.transactionRow(t: Tx, showHousehold: Boolean): Triple<String, String, String> {
    val budget = budget(t.budgetId)
    val subtitle = listOfNotNull(day(t.date), budget?.name, if (showHousehold) householdName(t.householdId) else null).joinToString(" · ")
    return Triple(budget?.iconName ?: "banknote", budget?.colorHex ?: "#8E8E93", subtitle)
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

// MARK: - Buchungen

private fun fold(text: String) =
    java.text.Normalizer.normalize(text, java.text.Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "").lowercase()

private fun dayTitle(date: LocalDate): String = when (date) {
    LocalDate.now() -> Texts.s(R.string.shell_today)
    LocalDate.now().minusDays(1) -> Texts.s(R.string.shell_yesterday)
    else -> Texts.formatter(R.string.shell_fmt_weekday_date).format(date)
}

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun TransactionsScreen(
    snapshot: Snapshot, selected: String?, month: YearMonth, onMonth: (YearMonth) -> Unit, onEdit: (Editor) -> Unit,
    onDelete: (String) -> Unit = {},
) {
    var dayFilter by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<LocalDate?>(null) }
    var budgetFilter by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    var typeFilter by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<TransactionType?>(null) }
    var filtering by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<Tx?>(null) }
    val filterActive = dayFilter != null || budgetFilter != null || typeFilter != null
    var query by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf("") }
    val needle = fold(query.trim())
    val items = snapshot.transactions.filter { (selected == null || it.householdId == selected) && YearMonth.from(it.date) == month }
        .filter { dayFilter == null || it.date == dayFilter }
        .filter { when (budgetFilter) { null -> true; "none" -> it.budgetId == null; else -> it.budgetId == budgetFilter } }
        .filter { typeFilter == null || it.type == typeFilter }
        .filter { needle.isEmpty() || fold(it.title + " " + it.note + " " + snapshot.budget(it.budgetId)?.name.orEmpty()).contains(needle) }
    val groups = items.groupBy { it.date }.toSortedMap(compareByDescending<LocalDate> { it })
    var searching by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf(false) }
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    val showHousehold = selected == null && snapshot.households.size > 1
    val searchLabel = stringResource(R.string.shell_search_transactions)
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer.copy(alpha = 0.6f)).padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            if (searching) {
                androidx.compose.material3.OutlinedTextField(
                    query, { query = it }, singleLine = true, placeholder = { Text(stringResource(R.string.shell_search_transactions)) },
                    shape = androidx.compose.foundation.shape.RoundedCornerShape(10.dp),
                    modifier = Modifier.weight(1f),
                )
                IconButton(onClick = { query = ""; searching = false }) {
                    Icon(Icons.Filled.Clear, stringResource(R.string.shell_close_search), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            } else {
                val tone = androidx.compose.material3.ButtonDefaults.filledTonalButtonColors(
                    containerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.15f), contentColor = MaterialTheme.colorScheme.primary,
                )
                androidx.compose.material3.FilledTonalButton(onClick = { filtering = true }, colors = tone, modifier = Modifier.height(36.dp), contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp)) {
                    Icon(Icons.Filled.FilterList, null, modifier = Modifier.size(20.dp))
                    Text(stringResource(R.string.shell_filter_button), Modifier.padding(start = 6.dp), style = MaterialTheme.typography.labelLarge)
                }
                androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
                androidx.compose.material3.FilledTonalButton(onClick = { searching = true }, colors = tone, modifier = Modifier.height(36.dp).semantics { contentDescription = searchLabel }, contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp)) {
                    Icon(Icons.Filled.Search, null, modifier = Modifier.size(20.dp))
                }
            }
        }
        if (items.isEmpty()) {
            Column(Modifier.weight(1f).fillMaxWidth().padding(bottom = 88.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Icon(Icons2.of("list.bullet.rectangle"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f), modifier = Modifier.size(48.dp))
                val narrowed = needle.isNotEmpty() || filterActive
                Text(if (narrowed) stringResource(R.string.shell_no_matching_transactions) else stringResource(R.string.shell_no_transactions_yet), Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Text(if (narrowed) stringResource(R.string.shell_change_search) else stringResource(R.string.shell_transactions_appear_here), Modifier.padding(top = 4.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
            }
        } else LazyColumn(Modifier.weight(1f).fillMaxWidth()) {
            for ((date, rows) in groups) {
                item(key = "day-$date") {
                    Column(Modifier.padding(horizontal = 16.dp).padding(top = 18.dp)) {
                        Text(dayTitle(date), Modifier.padding(start = 16.dp, bottom = 10.dp), fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        androidx.compose.material3.Surface(shape = androidx.compose.foundation.shape.RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
                            Column {
                                rows.forEachIndexed { index, t -> androidx.compose.runtime.key(t.id) {
                                    val current by androidx.compose.runtime.rememberUpdatedState(t)
                                    val dismiss = androidx.compose.material3.rememberSwipeToDismissBoxState(
                                        confirmValueChange = { value ->
                                            if (value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart) deleting = current
                                            // Von links nach rechts: Bearbeiten (iOS zeigt beide Knöpfe am rechten Rand).
                                            if (value == androidx.compose.material3.SwipeToDismissBoxValue.StartToEnd) onEdit(Editor.Transaction(current, null))
                                            false
                                        },
                                    )
                                    androidx.compose.material3.SwipeToDismissBox(
                                        state = dismiss,
                                        backgroundContent = {
                                            val swiping = dismiss.dismissDirection != androidx.compose.material3.SwipeToDismissBoxValue.Settled
                                            val editing = dismiss.dismissDirection == androidx.compose.material3.SwipeToDismissBoxValue.StartToEnd
                                            Row(
                                                Modifier.fillMaxWidth().background(if (!swiping) Color.Transparent else if (editing) Ios.orange() else Ios.red()).padding(horizontal = 20.dp),
                                                horizontalArrangement = if (editing) Arrangement.Start else Arrangement.End, verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                if (swiping) Icon(if (editing) Icons.Filled.Edit else Icons.Filled.Delete, if (editing) stringResource(R.string.shell_edit) else stringResource(R.string.shell_delete), tint = Color.White)
                                            }
                                        },
                                    ) {
                                        Box(Modifier.background(MaterialTheme.colorScheme.surfaceContainer)) {
                                            TransactionRow(snapshot, t, showHousehold, onClick = { onEdit(Editor.Transaction(t, null)) }, onLongClick = { menuFor = t.id })
                                            androidx.compose.material3.DropdownMenu(expanded = menuFor == t.id, onDismissRequest = { menuFor = null }) {
                                                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { menuFor = null; onEdit(Editor.Transaction(t, null)) })
                                                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menuFor = null; deleting = t })
                                            }
                                        }
                                    }
                                    if (index < rows.lastIndex) HorizontalDivider(Modifier.padding(start = 76.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                                } }
                            }
                        }
                    }
                }
            }
            item { androidx.compose.foundation.layout.Spacer(Modifier.padding(60.dp)) }
        }
    }
    deleting?.let { tx ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(stringResource(R.string.shell_delete_transaction_title)) },
            text = { Text(transactionDeletionText(tx.title, tx.hasReceipt, tx.hasLinkedContribution)) },
            confirmButton = { TextButton(onClick = { deleting = null; onDelete(tx.id) }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    if (filtering) {
        val budgets = snapshot.budgets.filter { !it.isArchived && (selected == null || it.householdId == selected) }.sortedBy { it.name.lowercase() }
        androidx.compose.material3.ModalBottomSheet(onDismissRequest = { filtering = false }, containerColor = MaterialTheme.colorScheme.background, sheetState = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
                Box(Modifier.fillMaxWidth().padding(bottom = 8.dp), contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.shell_filter_title), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    TextButton(onClick = { filtering = false }, modifier = Modifier.align(Alignment.CenterEnd)) { Text(stringResource(R.string.shell_done)) }
                }
                FilterSection(stringResource(R.string.shell_days)) {
                    FilterLine(stringResource(R.string.shell_all_days), "calendar", dayFilter == null) { dayFilter = null }
                    FormRow(stringResource(R.string.shell_select_day)) { DatePill(dayFilter ?: if (YearMonth.from(LocalDate.now()) == month) LocalDate.now() else month.atDay(1)) { dayFilter = it } }
                }
                FilterSection(stringResource(R.string.shell_budget)) {
                    FilterLine(stringResource(R.string.shell_all_budgets), "square.grid.2x2", budgetFilter == null) { budgetFilter = null }
                    FilterLine(stringResource(R.string.shell_no_budget), "tray", budgetFilter == "none") { budgetFilter = "none" }
                    for (b in budgets) FilterLine(b.name, b.iconName, budgetFilter == b.id) { budgetFilter = b.id }
                }
                FilterSection(stringResource(R.string.shell_transaction_type)) {
                    FilterLine(stringResource(R.string.shell_all_types), "arrow.up.arrow.down", typeFilter == null) { typeFilter = null }
                    for (type in TransactionType.entries) FilterLine(type.title, typeIcon(type), typeFilter == type) { typeFilter = type }
                }
                if (filterActive) {
                    androidx.compose.foundation.layout.Spacer(Modifier.padding(top = 16.dp))
                    androidx.compose.material3.Surface(shape = androidx.compose.foundation.shape.RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
                        Text(stringResource(R.string.shell_reset_filters), Modifier.clickable { dayFilter = null; budgetFilter = null; typeFilter = null }.padding(16.dp), color = Ios.red())
                    }
                }
            }
        }
    }
}

private fun typeIcon(type: TransactionType) = when (type) {
    TransactionType.EXPENSE -> "arrow.up.right"
    TransactionType.INCOME -> "arrow.down.left"
    TransactionType.REFUND -> "arrow.uturn.backward"
}

@Composable
private fun FilterSection(title: String, content: @Composable () -> Unit) {
    Text(title, Modifier.padding(start = 16.dp, top = 16.dp, bottom = 6.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    androidx.compose.material3.Surface(shape = androidx.compose.foundation.shape.RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
        Column { content() }
    }
}

@Composable
private fun FilterLine(title: String, icon: String, selected: Boolean, onClick: () -> Unit) {
    val tone = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons2.of(icon), null, tint = tone, modifier = Modifier.size(22.dp))
        Text(title, Modifier.weight(1f), color = tone)
        if (selected) Icon(Icons.Filled.Check, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
    }
}

/** Zeile einer Buchung wie in iOS: Symbol, Titel, Budget; rechts Betrag und Datum. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun TransactionRow(snapshot: Snapshot, t: Tx, showHousehold: Boolean, onClick: () -> Unit, onLongClick: () -> Unit) {
    val budget = snapshot.budget(t.budgetId)
    val tone = when (t.type) {
        TransactionType.EXPENSE -> Ios.red()
        TransactionType.INCOME -> Ios.green()
        TransactionType.REFUND -> if (LocalDark.current) Color(0xFF0A84FF) else Color(0xFF007AFF)
    }
    val accent = budget?.let { hex(it.colorHex) } ?: tone
    Row(
        Modifier.fillMaxWidth().combinedClickable(onLongClick = onLongClick, onClick = onClick).padding(horizontal = 16.dp, vertical = 18.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(Modifier.size(44.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(11.dp)).background(accent.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
            Icon(Icons2.of(budget?.iconName ?: typeIcon(t.type)), null, tint = accent, modifier = Modifier.size(20.dp))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(t.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
            if (t.hasReceipt) Text(stringResource(R.string.shell_receipt), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            t.roundUpOriginal?.let { original ->
                Text(roundUpLine(original, t.amount, ::money), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
            }
            if (budget != null) Text(budget.name, style = MaterialTheme.typography.bodySmall, color = accent, maxLines = 1)
            if (showHousehold) snapshot.householdName(t.householdId).let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1) }
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(money(t.signed), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = tone)
            Text(day(t.date), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

// MARK: - Budgets

@Composable
fun BudgetsScreen(
    snapshot: Snapshot, selected: String?, month: YearMonth, onMonth: (YearMonth) -> Unit, onEdit: (Editor) -> Unit,
    onOpen: (de.pasukistudio.elyrabudget.data.Budget) -> Unit = { onEdit(Editor.BudgetItem(it, null)) },
    onReorder: (List<String>) -> Unit = {}, sorting: Boolean = false, onSorting: (Boolean) -> Unit = {},
    onArchive: (String) -> Unit = {}, onDelete: (String) -> Unit = {},
) {
    val items = snapshot.budgets.filter { (selected == null || it.householdId == selected) && !it.isArchived }
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.Budget?>(null) }
    if (sorting) ManagePage(
        stringResource(R.string.shell_manage_budgets), listOf(null to items.map { ManageItem(it.id, it.name, null, it.iconName, it.colorHex) }),
        stringResource(R.string.shell_no_budgets), stringResource(R.string.shell_create_budget_first), { onReorder(it); onSorting(false) }, { onSorting(false) },
        ManageActions(
            edit = { id -> snapshot.budget(id)?.let { onEdit(Editor.BudgetItem(it, null)) } },
            archive = onArchive, delete = onDelete,
            deleteQuestion = { Texts.s(R.string.shell_delete_budget_title) to budgetDeletionText(it.name) },
        ),
    )
    deleting?.let { b ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(stringResource(R.string.shell_delete_budget_title)) },
            text = { Text(budgetDeletionText(b.name)) },
            confirmButton = { TextButton(onClick = { deleting = null; onDelete(b.id) }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    if (items.isEmpty()) {
        Column(Modifier.fillMaxSize().padding(bottom = 88.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(Icons.Filled.PieChart, null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f), modifier = Modifier.size(48.dp))
            Text(stringResource(R.string.shell_no_budgets_yet), Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text(
                stringResource(R.string.shell_budgets_empty_text), Modifier.padding(horizontal = 32.dp).padding(top = 4.dp),
                color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            )
            Button(onClick = { onEdit(Editor.BudgetItem(null, selected)) }, Modifier.padding(top = 16.dp)) { Text(stringResource(R.string.shell_create_budget)) }
        }
        return
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        items(items, key = { it.id }) { budget ->
            val usage = snapshot.budgetUsage(budget.id, month)
            val progress = if (budget.limit.signum() > 0) (usage.toDouble() / budget.limit.toDouble()).coerceIn(0.0, 1.0) else 0.0
            val accent = hex(budget.colorHex)
            Box {
                Card(Modifier, radius = 18.dp, padding = 16.dp, outline = true, onClick = { onOpen(budget) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            SquareBadge(budget.iconName, budget.colorHex, 46)
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(budget.name, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                if (selected == null && snapshot.households.size > 1) {
                                    Text(snapshot.householdName(budget.householdId), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                                }
                            }
                            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(money(usage), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                                Text(
                                    if (budget.limit.signum() > 0) stringResource(R.string.shell_of_amount, money(budget.limit)) else stringResource(R.string.shell_no_limit),
                                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        if (budget.limit.signum() > 0) {
                            val rest = budget.limit - usage
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Bar(progress, accent, height = 4.dp)
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                    Text(
                                        if (rest.signum() >= 0) stringResource(R.string.shell_available_amount, money(rest.abs())) else stringResource(R.string.shell_over_limit_amount, money(rest.abs())),
                                        style = MaterialTheme.typography.bodyLarge, color = if (rest.signum() >= 0) MaterialTheme.colorScheme.onSurfaceVariant else Ios.red(),
                                    )
                                    Text(
                                        stringResource(R.string.shell_percent_used, usedPercent(usage, budget.limit)),
                                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            }
                        }
                    }
                }
                Box(Modifier.matchParentSize().combinedClickable(onLongClick = { menuFor = budget.id }, onClick = { onOpen(budget) }))
                androidx.compose.material3.DropdownMenu(expanded = menuFor == budget.id, onDismissRequest = { menuFor = null }) {
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { menuFor = null; onEdit(Editor.BudgetItem(budget, null)) })
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_archive_action)) }, leadingIcon = { Icon(Icons.Filled.Archive, null) }, onClick = { menuFor = null; onArchive(budget.id) })
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menuFor = null; deleting = budget })
                }
            }
        }
        item { androidx.compose.foundation.layout.Spacer(Modifier.padding(40.dp)) }
    }
}

// MARK: - Fixkosten

@Composable
fun FixedCostsScreen(snapshot: Snapshot, repo: Repository, selected: String?, onEdit: (Editor) -> Unit) {
    val items = de.pasukistudio.elyrabudget.data.fixedCostsInDisplayOrder(snapshot.fixedCosts.filter { selected == null || it.householdId == selected })
    val today = LocalDate.now()
    val paidOff = items.filter { InstallmentSchedule.of(it, snapshot.transactions)?.isPaidOff == true }
    val active = items.filter { it !in paidOff && !it.isCurrentlyPaused(today) }
    val paused = items.filter { it !in paidOff && it.isCurrentlyPaused(today) }
    val monthly = active.fold(BigDecimal.ZERO) { sum, c -> sum + c.monthlyAmount(snapshot.transactions) }
    val yearly = active.fold(BigDecimal.ZERO) { sum, c -> sum + c.yearlyAmount(snapshot.transactions) }
    val pending = repo.pendingManualBookings().filter { (c, _) -> selected == null || c.householdId == selected }
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.FixedCost?>(null) }
    var historyFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.FixedCost?>(null) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.FixedCost?>(null) }
    deleting?.let { cost ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null }, title = { Text(stringResource(R.string.shell_delete_fixed_title)) },
            text = { Text(fixedCostDeletionText(cost.title)) },
            confirmButton = { TextButton(onClick = { repo.deleteFixedCost(cost.id); deleting = null }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    menuFor?.let { cost ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { menuFor = null },
            title = { Text(cost.title) },
            text = {
                Column {
                    TextButton(onClick = { menuFor = null; historyFor = cost }) { Text(stringResource(R.string.shell_show_history)) }
                    if (!cost.isInstallment) TextButton(onClick = { menuFor = null; onEdit(Editor.Saving(null, null, cost)) }) { Text(stringResource(R.string.shell_create_goal)) }
                }
            },
            confirmButton = { TextButton(onClick = { menuFor = null }) { Text(stringResource(R.string.shell_close)) } },
        )
    }
    var paying by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.FixedCost?>(null) }
    historyFor?.let { cost -> FixedCostHistoryDialog(snapshot, cost, onSpecialPayment = { paying = cost }) { historyFor = null } }
    paying?.let { SpecialPaymentEditor(it, snapshot, repo) { paying = null } }
    val accentColor = MaterialTheme.colorScheme.primary
    @Composable
    fun costRow(cost: de.pasukistudio.elyrabudget.data.FixedCost) {
        val budget = snapshot.budget(cost.budgetId)
        val plan = InstallmentSchedule.of(cost, snapshot.transactions)
        val next = cost.nextOpenDue(snapshot.transactions) // wie iOS: auch ein überfälliger, ungebuchter Termin
        val tint = budget?.let { hex(it.colorHex) } ?: accentColor
        val current by androidx.compose.runtime.rememberUpdatedState(cost)
        val dismiss = androidx.compose.material3.rememberSwipeToDismissBoxState(
            confirmValueChange = { value ->
                if (value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart) deleting = current
                false
            },
        )
        androidx.compose.material3.SwipeToDismissBox(
            state = dismiss, enableDismissFromStartToEnd = false,
            backgroundContent = {
                val swiping = dismiss.dismissDirection != androidx.compose.material3.SwipeToDismissBoxValue.Settled
                Row(Modifier.fillMaxWidth().background(if (swiping) Ios.red() else Color.Transparent).padding(horizontal = 20.dp), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
                    if (swiping) Icon(Icons.Filled.Delete, stringResource(R.string.shell_delete), tint = Color.White)
                }
            },
        ) {
            Box(Modifier.background(MaterialTheme.colorScheme.surfaceContainer)) {
            Row(
                Modifier.fillMaxWidth().combinedClickable(onLongClick = { menuFor = cost }, onClick = { onEdit(Editor.Fixed(cost, null)) })
                    .padding(horizontal = 16.dp, vertical = 14.dp).let { if (cost.isCurrentlyPaused(LocalDate.now())) it.alpha(0.6f) else it },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(Icons2.of(budget?.iconName ?: "calendar"), null, tint = tint, modifier = Modifier.size(28.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(cost.title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                    if (plan != null) {
                        Text(InstallmentText.status(plan, ::money), style = MaterialTheme.typography.bodyMedium, color = if (plan.overpaid.signum() > 0) Ios.red() else MaterialTheme.colorScheme.onSurfaceVariant)
                        Bar(InstallmentText.progress(plan), accentColor, height = 4.dp)
                    } else {
                        Text(cost.frequency.title, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(cost.schedule.title, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    // Abbezahlt steht der Gesamtbetrag da, bei der letzten Rate ihr Rest.
                    val shown = if (plan == null) cost.amount else plan.upcoming.firstOrNull()?.amount ?: if (plan.isPaidOff) plan.total else cost.amount
                    Text(money(shown), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    if (next != null) {
                        val (line, overdue) = dueLine(next)
                        Text(line, style = MaterialTheme.typography.bodySmall, color = if (overdue) Ios.red() else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            }
        }
    }
    @Composable
    fun costSection(title: String, list: List<de.pasukistudio.elyrabudget.data.FixedCost>) {
        FormSection(title) {
            list.forEachIndexed { i, c -> costRow(c); if (i < list.lastIndex) FormDivider() }
        }
    }
    if (items.isEmpty()) {
        Column(Modifier.fillMaxSize().padding(horizontal = 32.dp).padding(bottom = 88.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(Icons2.of("calendar"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f), modifier = Modifier.size(48.dp))
            Text(stringResource(R.string.shell_no_fixed_yet), Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text(stringResource(R.string.shell_fixed_empty_text), Modifier.padding(top = 4.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            androidx.compose.material3.Button(onClick = { onEdit(Editor.Fixed(null, selected)) }, modifier = Modifier.padding(top = 20.dp)) { Text(stringResource(R.string.shell_add_fixed)) }
        }
        return
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 120.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
        item {
            FormCard {
                Column(Modifier.padding(horizontal = 17.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(R.string.shell_overview), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(stringResource(R.string.shell_monthly), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(money(monthly), fontSize = 19.sp, fontWeight = FontWeight.Bold)
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(stringResource(R.string.shell_yearly), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(money(yearly), fontSize = 19.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }
        if (pending.isNotEmpty()) item {
            FormSection(stringResource(R.string.shell_due)) {
                if (pending.size > 1) {
                    Text(
                        stringResource(R.string.shell_book_all_due),
                        Modifier.fillMaxWidth().clickable { repo.bookFixedCostsNow(pending) }.padding(horizontal = 17.dp, vertical = 16.dp),
                        color = MaterialTheme.colorScheme.primary,
                    )
                    FormDivider()
                }
                pending.forEachIndexed { index, (cost, due) ->
                    var skipMenu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
                    Box {
                    Row(Modifier.fillMaxWidth().combinedClickable(onLongClick = { skipMenu = true }, onClick = {}).padding(horizontal = 17.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(cost.title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                            Text(day(due), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Button(onClick = { repo.bookFixedCostNow(cost, due) }) { Text(stringResource(R.string.shell_book_now)) }
                    }
                    androidx.compose.material3.DropdownMenu(expanded = skipMenu, onDismissRequest = { skipMenu = false }) {
                        androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_skip)) }, onClick = { skipMenu = false; repo.skipFixedCost(cost, due) })
                    }
                    }
                    if (index < pending.lastIndex) FormDivider()
                }
            }
        }
        if (active.isNotEmpty()) item { costSection(stringResource(R.string.shell_active), active) }
        if (paused.isNotEmpty()) item { costSection(stringResource(R.string.shell_paused), paused) }
        if (paidOff.isNotEmpty()) item { costSection(stringResource(R.string.shell_paid_off), paidOff) }
    }
}

// MARK: - Sparen

@Composable
fun SavingsScreen(
    snapshot: Snapshot, selected: String?, month: YearMonth, onEdit: (Editor) -> Unit,
    onOpen: (String) -> Unit = { id -> snapshot.goal(id)?.let { onEdit(Editor.Contribution(it)) } },
    onReorder: (List<String>) -> Unit = {}, sorting: Boolean = false, onSorting: (Boolean) -> Unit = {},
    onArchive: (String) -> Unit = {}, onDelete: (String) -> Unit = {},
) {
    val items = snapshot.goals.filter { (selected == null || it.householdId == selected) && !it.isArchived }
    if (sorting) ManagePage(
        stringResource(R.string.shell_manage),
        listOf(
            stringResource(R.string.shell_goals) to items.filter { !it.isReserve }.map { ManageItem(it.id, it.name, stringResource(R.string.shell_goal), it.iconName, it.colorHex) },
            stringResource(R.string.shell_reserves) to items.filter { it.isReserve }.map { ManageItem(it.id, it.name, stringResource(R.string.shell_free_reserve), it.iconName, it.colorHex) },
        ),
        stringResource(R.string.shell_no_active_items), stringResource(R.string.shell_create_goal_or_reserve_first), { onReorder(it); onSorting(false) }, { onSorting(false) },
        ManageActions(
            edit = { id -> snapshot.goal(id)?.let { onEdit(Editor.Saving(it, null)) } },
            archive = onArchive, delete = onDelete,
            deleteQuestion = { item ->
                val reserve = snapshot.goal(item.id)?.isReserve == true
                (if (reserve) Texts.s(R.string.shell_delete_reserve_title) else Texts.s(R.string.shell_delete_goal_title)) to goalDeletionText(item.name, reserve)
            },
        ),
    )
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    var archiving by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.Goal?>(null) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.Goal?>(null) }
    archiving?.let { g ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { archiving = null }, title = { Text(stringResource(R.string.shell_move_to_archive_title)) },
            text = { Text(stringResource(R.string.shell_archive_note, g.name)) },
            confirmButton = { androidx.compose.material3.TextButton(onClick = { onArchive(g.id); archiving = null }) { Text(stringResource(R.string.shell_archive_action)) } },
            dismissButton = { androidx.compose.material3.TextButton(onClick = { archiving = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    deleting?.let { g ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null }, title = { Text(if (g.isReserve) stringResource(R.string.shell_delete_reserve_title) else stringResource(R.string.shell_delete_goal_title)) },
            text = { Text(goalDeletionText(g.name, g.isReserve)) },
            confirmButton = { androidx.compose.material3.TextButton(onClick = { onDelete(g.id); deleting = null }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { androidx.compose.material3.TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    if (items.isEmpty()) {
        Column(Modifier.fillMaxSize().padding(horizontal = 32.dp).padding(bottom = 88.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(Icons2.of("banknote"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f), modifier = Modifier.size(48.dp))
            Text(stringResource(R.string.shell_no_goals_yet), Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text(stringResource(R.string.shell_goals_empty_text), Modifier.padding(top = 4.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            var add by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
            Box(Modifier.padding(top = 20.dp)) {
                androidx.compose.material3.Button(onClick = { add = true }) { Text(stringResource(R.string.shell_add)) }
                androidx.compose.material3.DropdownMenu(expanded = add, onDismissRequest = { add = false }) {
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_goal)) }, onClick = { add = false; onEdit(Editor.Saving(null, selected, null, false)) })
                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_reserve)) }, onClick = { add = false; onEdit(Editor.Saving(null, selected, null, true)) })
                }
            }
        }
        return
    }
    val asOf = month.atEndOfMonth()
    val goals = items.filter { !it.isReserve }
    val reserves = items.filter { it.isReserve }
    @Composable
    fun goalCard(goal: de.pasukistudio.elyrabudget.data.Goal) {
        val saved = goal.saved(asOf)
        val target = goal.targetAmount?.takeIf { it.signum() > 0 }
        val progress = target?.let { (saved.toDouble() / it.toDouble()).coerceIn(0.0, 1.0) } ?: 0.0
        val accent = hex(goal.colorHex)
        // Wie iOS: Wischen nach links bietet „Archivieren“ an.
        val current by androidx.compose.runtime.rememberUpdatedState(goal)
        val dismiss = androidx.compose.material3.rememberSwipeToDismissBoxState(
            confirmValueChange = { value ->
                if (value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart) archiving = current
                false
            },
        )
        androidx.compose.material3.SwipeToDismissBox(
            state = dismiss, enableDismissFromStartToEnd = false,
            backgroundContent = {
                if (dismiss.dismissDirection != androidx.compose.material3.SwipeToDismissBoxValue.Settled) {
                    Row(
                        Modifier.fillMaxSize().padding(horizontal = 16.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(18.dp))
                            .background(Ios.orange()).padding(horizontal = 20.dp),
                        horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically,
                    ) { Icon(Icons.Filled.Archive, stringResource(R.string.shell_archive_action), tint = Color.White) }
                }
            },
        ) {
        Box {
            Card(Modifier.padding(horizontal = 16.dp), radius = 18.dp, padding = 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        SquareBadge(goal.iconName, goal.colorHex, 46)
                        Text(goal.name, Modifier.weight(1f), fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(money(saved), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                            if (target != null) Text(stringResource(R.string.shell_goal_of_target, money(target)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    if (!goal.isReserve) {
                        Bar(progress, if (progress >= 1.0) Ios.green() else MaterialTheme.colorScheme.primary, height = 4.dp)
                        goal.targetDate?.let {
                            Text(stringResource(R.string.shell_goal_by, day(it)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(Icons2.of(if (goal.automatic) "arrow.triangle.2.circlepath" else "hand.tap.fill"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(16.dp))
                        Text(
                            if (goal.automatic) stringResource(R.string.shell_automatic_frequency, goal.frequency.title.lowercase(Texts.locale)) else stringResource(R.string.shell_manual_deposit),
                            Modifier.weight(1f), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        snapshot.budget(goal.budgetId)?.let { Text(it.name, style = MaterialTheme.typography.bodySmall, color = hex(it.colorHex)) }
                        androidx.compose.material3.FilledTonalButton(
                            onClick = { onEdit(Editor.Contribution(goal)) },
                            contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp, vertical = 4.dp),
                            modifier = Modifier.height(34.dp),
                        ) { Text(stringResource(R.string.shell_deposit), fontSize = 15.sp) }
                    }
                }
            }
            Box(Modifier.matchParentSize().padding(end = 120.dp).combinedClickable(onLongClick = { menuFor = goal.id }, onClick = { onOpen(goal.id) }))
            androidx.compose.material3.DropdownMenu(expanded = menuFor == goal.id, onDismissRequest = { menuFor = null }) {
                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { menuFor = null; onEdit(Editor.Saving(goal, null)) })
                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_archive_action)) }, leadingIcon = { Icon(Icons.Filled.Archive, null) }, onClick = { menuFor = null; archiving = goal })
                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menuFor = null; deleting = goal })
            }
        }
        }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(top = 8.dp, bottom = 120.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (goals.isNotEmpty()) {
            item { Text(stringResource(R.string.shell_goals), Modifier.padding(horizontal = 32.dp, vertical = 4.dp), fontSize = 20.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            items(goals, key = { it.id }) { goalCard(it) }
        }
        if (reserves.isNotEmpty()) {
            item { Text(stringResource(R.string.shell_reserves), Modifier.padding(horizontal = 32.dp, vertical = 4.dp), fontSize = 20.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            items(reserves, key = { it.id }) { goalCard(it) }
        }
    }
}

/**
 * Termine ohne Doppelte, neueste zuerst. Bewusst über `toList()`: `SortedSet.reversed()` gibt es erst ab Android 15,
 * die App läuft ab Android 8.
 */
internal fun historyDates(booked: Collection<LocalDate>, scheduled: Collection<LocalDate>): List<LocalDate> =
    (booked + scheduled).toSortedSet().toList().reversed()

/** Alle gebuchten und geplanten Termine einer Fixkost, neueste zuerst; bei einer Ratenzahlung mit ihrem Stand. */
@Composable
private fun FixedCostHistoryDialog(snapshot: Snapshot, cost: de.pasukistudio.elyrabudget.data.FixedCost, onSpecialPayment: () -> Unit, onDismiss: () -> Unit) {
    val today = LocalDate.now()
    val plan = InstallmentSchedule.of(cost, snapshot.transactions)
    val own = snapshot.transactions.filter { it.fixedCostId == cost.id }
    val booked = own.filter { it.fixedCostOccurrence != null }.associateBy { it.fixedCostOccurrence!! }
    // Eine Ratenzahlung hat nach der letzten Rate keinen Termin mehr.
    val next = if (plan != null) plan.upcoming.firstOrNull { it.date > today }?.date else cost.nextDue(today.plusDays(1), booked.keys)
    val scheduled = cost.plannedPayments(next ?: today, snapshot.transactions)
    val dates = historyDates(booked.keys, scheduled.map { it.date })
    val special = if (plan == null) emptyList() else own.filter { it.fixedCostOccurrence == null }.sortedByDescending { it.date }
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(cost.title) },
        text = {
            if (dates.isEmpty() && plan == null) Text(stringResource(R.string.shell_history_empty))
            else Column(Modifier.verticalScroll(androidx.compose.foundation.rememberScrollState())) {
                if (plan != null) InstallmentSummary(cost, plan, onSpecialPayment)
                if (special.isNotEmpty()) {
                    Text(stringResource(R.string.shell_special_payments), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    special.forEach { payment ->
                        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                            Text(day(payment.date), Modifier.weight(1f))
                            Text(money(payment.amount))
                        }
                    }
                }
                dates.forEach { date ->
                    val tx = booked[date]
                    val status = when {
                        tx != null -> when (tx.fixedCostAutomatic) { true -> stringResource(R.string.shell_booked_automatically); false -> stringResource(R.string.shell_booked_manually); null -> stringResource(R.string.shell_booked) }
                        date <= today && !cost.automatic -> stringResource(R.string.shell_due_manual_pending)
                        else -> stringResource(R.string.shell_scheduled)
                    }
                    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(day(date), fontWeight = FontWeight.SemiBold)
                            Text(status, style = MaterialTheme.typography.bodySmall, color = if (tx != null) Ios.green() else MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Text(money(tx?.amount ?: scheduled.firstOrNull { it.date == date }?.amount ?: cost.amount), color = if (tx == null) MaterialTheme.colorScheme.onSurfaceVariant else Color.Unspecified)
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.shell_done)) } },
    )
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
