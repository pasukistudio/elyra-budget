package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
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
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.AnalyticsMonth
import de.pasukistudio.elyrabudget.data.AnalyticsSummary
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.DayBudget
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
import de.pasukistudio.elyrabudget.data.OverviewCard
import de.pasukistudio.elyrabudget.data.OverviewCardLayout
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.plannedPayments
import de.pasukistudio.elyrabudget.data.upcomingFixedCosts
import java.math.BigDecimal
import java.text.NumberFormat
import java.time.LocalDate
import java.time.YearMonth

// MARK: - Zahlen

/** Eine Zeile der Fixkosten-Karte. [amount] ist der Betrag dieses Termins; die letzte Rate ist kleiner. */
internal data class FixedCostRow(val cost: FixedCost, val date: LocalDate, val amount: BigDecimal, val isDue: Boolean)

/** Der nächste Schritt in einem Bereich ohne eine einzige Buchung, wie `OverviewStart` in iOS. */
internal data class OverviewStart(val offersBudget: Boolean, /** Die Karten sagten nur, dass es nichts gibt. */ val hidesEmptyCards: Boolean) {
    companion object {
        /** Null, sobald etwas gebucht ist. */
        fun of(hasBookings: Boolean, hasBudgets: Boolean, hasPlans: Boolean): OverviewStart? =
            if (hasBookings) null else OverviewStart(offersBudget = !hasBudgets, hidesEmptyCards = !hasBudgets && !hasPlans)
    }
}

/** Alles, was die Karten zeigen, einmal je Stand gerechnet (iOS `OverviewView+Metrics`). */
internal class OverviewFigures(
    private val snapshot: Snapshot, private val selected: String?, private val currency: String, val month: YearMonth,
    /** Fällige, nicht gebuchte Termine aller Bereiche (`Repository.pendingManualBookings`). */
    pending: List<Pair<FixedCost, LocalDate>>,
    private val today: LocalDate = LocalDate.now(),
) {
    private val areas = snapshot.households.filter { !it.isArchived && AreaScope.contains(it, selected, currency) }
    private val areaIds = areas.map { it.id }.toSet()
    private val isCurrentMonth = month == YearMonth.from(today)

    /** Der gewählte Bereich. */
    val area = snapshot.household(selected)
    val transactions = snapshot.transactions.filter { it.householdId in areaIds }

    /** Neueste zuerst. */
    val monthTransactions = transactions.filter { YearMonth.from(it.date) == month }.sortedByDescending { it.bookedAt }
    val summary = AnalyticsSummary.of(snapshot, monthTransactions)
    val limit: BigDecimal = areas.fold(BigDecimal.ZERO) { sum, h -> sum + snapshot.effectiveMonthlyBudget(h, month) }
    val status = MonthlyBudgetStatus.resolve(
        summary.spent, limit, (area?.greenThreshold ?: 70) / 100.0, (area?.orangeThreshold ?: 100) / 100.0,
    )

    /** Was je Resttag bleibt; null ohne Limit, ohne Rest und außerhalb des laufenden Monats. */
    val perRemainingDay: BigDecimal? =
        if (limit.signum() > 0 && limit > summary.spent) DayBudget.of(snapshot, areaIds, month, limit, today).perRemainingDay(today) else null

    /** Was im Monat zählt, also auch beendete Budgets in den Monaten, in denen sie benutzt wurden. */
    val budgets = snapshot.budgetsIn(month).filter { it.householdId in areaIds }
    private val usage = monthTransactions.filter { it.budgetId != null }.groupBy { it.budgetId }
        .mapValues { (_, rows) -> rows.fold(BigDecimal.ZERO) { sum, t -> sum + snapshot.impact(t) } }

    fun usage(budget: Budget): BigDecimal = usage[budget.id] ?: BigDecimal.ZERO

    fun status(budget: Budget): MonthlyBudgetStatus {
        val home = snapshot.household(budget.householdId)
        return MonthlyBudgetStatus.resolve(usage(budget), limit(budget), (home?.greenThreshold ?: 70) / 100.0, (home?.orangeThreshold ?: 100) / 100.0)
    }

    /** Das Limit, das der Monat hatte. */
    fun limit(budget: Budget): BigDecimal = budget.limitIn(month, YearMonth.from(today))

    fun share(budget: Budget): Double =
        if (limit(budget).signum() > 0) (usage(budget).toDouble() / limit(budget).toDouble()).coerceIn(0.0, 1.0) else 0.0

    /** Die drei knappsten: aufgebrauchte zuerst, dann nach Anteil, Verbrauch und Reihenfolge. */
    val tightestBudgets: List<Budget> = budgets.sortedWith(
        compareByDescending<Budget> { limit(it).signum() > 0 && usage(it) >= limit(it) }
            .thenByDescending { share(it) }.thenByDescending { usage(it) }.thenBy { it.sortOrder },
    ).take(3)

    /** Budgets mit Ausgaben, größte zuerst. */
    val spendings: List<Pair<Budget, BigDecimal>> =
        budgets.map { it to usage(it) }.filter { it.second.signum() > 0 }.sortedByDescending { it.second }

    private val costs = snapshot.fixedCosts.filter { it.householdId in areaIds }

    /** Offene Termine bis heute, wie unter „Fällig“ in den Fixkosten; nur im laufenden Monat. */
    val dueFixedCosts: List<FixedCostRow> = if (!isCurrentMonth) emptyList() else pending.filter { it.first.householdId in areaIds }.map { (cost, date) ->
        val amount = cost.plannedPayments(today, snapshot.transactions).firstOrNull { it.date == date }?.amount ?: cost.amount
        FixedCostRow(cost, date, amount, isDue = true)
    }

    /** Fällige zuerst, dann was im Monat noch kommt; höchstens drei. */
    val fixedCostRows: List<FixedCostRow> = run {
        val booked = snapshot.transactions.mapNotNull { t -> t.fixedCostId?.let { id -> t.fixedCostOccurrence?.let { id to it } } }.toSet()
        val planned = upcomingFixedCosts(costs, booked, month, limit = Int.MAX_VALUE, transactions = snapshot.transactions)
            .filter { !isCurrentMonth || it.second > today }
            .map { (cost, date) -> FixedCostRow(cost, date, cost.amount, isDue = false) }
        (dueFixedCosts + planned).take(3)
    }

    /** Sparen zeigt den Stand von heute, gleich welcher Monat gewählt ist. */
    private val goals = snapshot.goals.filter { !it.isArchived && it.householdId in areaIds }
    val hasGoals = goals.isNotEmpty()
    val saved: BigDecimal = goals.fold(BigDecimal.ZERO) { sum, g -> sum + g.saved }

    /** Die zwei nächsten Ziele; Rücklagen haben keinen Fortschritt. */
    val nextGoals: List<Goal> = goals.filter { it.targetAmount != null }
        .sortedWith(compareBy({ it.targetDate == null }, { it.targetDate }, { it.progress }, { it.sortOrder })).take(2)

    val history: List<AnalyticsMonth> by lazy { AnalyticsMonth.history(snapshot, transactions, month) }

    val start = OverviewStart.of(
        hasBookings = transactions.isNotEmpty(),
        hasBudgets = snapshot.budgets.any { !it.isArchived && it.householdId in areaIds },
        hasPlans = hasGoals || costs.isNotEmpty(),
    )
}

/** Ein Anteil in ganzen Prozent, in der Schreibweise der Sprache („54 %“, „54%“). */
internal fun percentText(share: Double): String = NumberFormat.getPercentInstance(Texts.locale).format(share)

/** Das Systemgrau von iOS, für alles ohne eigene Farbe. */
internal val NeutralGray = Color(0xFF8E8E93)

// MARK: - Übersicht

@Composable
fun OverviewScreen(
    vm: AppViewModel, snapshot: Snapshot, selected: String?, month: YearMonth,
    onEdit: (Editor) -> Unit, onOpen: (OverviewTarget) -> Unit, onBudget: (Budget) -> Unit, onStatistics: () -> Unit,
    reviewKey: String? = null, onDismissReview: () -> Unit = {},
    /** Nach „Am … buchen“: die ID der neuen Buchung und der gebuchte Termin. */
    onBooked: (String, FixedCost, LocalDate) -> Unit = { _, _, _ -> },
) {
    val currency = LocalCurrency.current
    val today = LocalDate.now()
    val pro by vm.isPro.collectAsState()
    val layout by vm.settings.overviewCards.collectAsState()
    val figures = remember(snapshot, selected, currency, month, today) {
        OverviewFigures(snapshot, selected, currency, month, vm.repo.pendingManualBookings(today), today)
    }
    var customizing by rememberSaveable { mutableStateOf(false) }
    val start = figures.start
    // In einem leeren Bereich hat nur der Budgetstand etwas zu sagen.
    val onlyStatus = start?.hidesEmptyCards == true

    // Frist oder „läuft wieder“ eines geteilten Bereichs steht über allen Karten.
    val sharing by vm.sharing.known.collectAsState()
    val hinted = snapshot.households.filter { !it.isArchived && sharing.overviewNotice(it.id) != null }
    LazyColumn(
        Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 16.dp + barSpace),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        if (hinted.isNotEmpty()) item(key = "sharing") { SharingOverviewHints(vm, hinted) }
        if (start != null) item(key = "start") {
            StartCard(
                start,
                onExpense = { onEdit(Editor.Transaction(null, selected, day = DayBudget.bookingDate(month).takeIf { it != LocalDate.now() })) },
                onBudget = { onEdit(Editor.BudgetItem(null, selected)) },
            )
        }
        if (reviewKey != null) item(key = "review") { ReviewHint(onStatistics, onDismissReview) }
        items(layout.visibleCards.filter { !onlyStatus || it == OverviewCard.STATUS }, key = { it.raw }) { card ->
            when (card) {
                OverviewCard.STATUS -> StatusCard(figures) { figures.area?.let { onEdit(Editor.MonthlyBudget(it, month)) } }
                OverviewCard.FIXED_COSTS -> FixedCostsCard(figures, today, { onOpen(OverviewTarget.FIXED_COSTS) }) { row ->
                    vm.repo.bookFixedCostNow(row.cost, row.date)?.let { onBooked(it, row.cost, row.date) }
                }
                OverviewCard.BUDGETS -> BudgetsCard(figures, { onOpen(OverviewTarget.BUDGETS) }, onBudget)
                OverviewCard.DISTRIBUTION -> DistributionCard(figures)
                OverviewCard.RECENT -> RecentCard(snapshot, figures, { onOpen(OverviewTarget.TRANSACTIONS) }) { onEdit(Editor.Transaction(it, null)) }
                OverviewCard.SAVINGS -> SavingsCard(figures) { onOpen(OverviewTarget.SAVINGS) }
                OverviewCard.STATISTICS -> StatisticsCard(figures, pro) {
                    if (pro) onStatistics() else vm.paywallFeature.value = StatisticsTexts.TEASER_FEATURE
                }
            }
        }
        if (layout.visibleCards.isEmpty()) item(key = "hidden") {
            Text(
                stringResource(R.string.overview_all_hidden), Modifier.fillMaxWidth().padding(top = 24.dp), textAlign = TextAlign.Center,
                style = DesignType.subheadline, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (!onlyStatus || layout != OverviewCardLayout.STANDARD) item(key = "customize") {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                TextButton(onClick = { customizing = true }, modifier = Modifier.heightIn(min = 48.dp)) {
                    val tint = MaterialTheme.colorScheme.primary.readable()
                    Icon(Icons2.of("rectangle.3.group"), null, Modifier.size(20.dp), tint = tint)
                    Text(
                        stringResource(R.string.overview_customize), Modifier.padding(start = 6.dp),
                        style = DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold), color = tint,
                    )
                }
            }
        }
    }
    if (customizing) OverviewCardsSheet(vm.settings) { customizing = false }
}

// MARK: - Hinweise

@Composable
private fun StartCard(start: OverviewStart, onExpense: () -> Unit, onBudget: () -> Unit) {
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.overview_start_title), Modifier.semantics { heading() }, style = DesignType.headline)
            EmptyText(stringResource(if (start.offersBudget) R.string.overview_start_with_budget else R.string.overview_start_text))
            DesignButton(stringResource(R.string.overview_first_expense), onExpense, Modifier.fillMaxWidth(), symbol = "plus", prominent = true)
            if (start.offersBudget) {
                DesignButton(stringResource(R.string.overview_create_budget), onBudget, Modifier.fillMaxWidth(), symbol = "chart.pie", onCard = true)
            }
        }
    }
}

/** Ein leises Angebot zum Monatsanfang; einmal ausgeblendet, kommt es in diesem Monat nicht wieder. */
@Composable
private fun ReviewHint(onOpen: () -> Unit, onDismiss: () -> Unit) {
    DesignCard(padding = 0.dp) {
        Row(Modifier.padding(start = 14.dp, end = 4.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Row(
                Modifier.weight(1f).heightIn(min = 48.dp).clip(RoundedCornerShape(12.dp)).clickable(role = Role.Button, onClick = onOpen),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Icon(Icons2.of("sparkles"), null, Modifier.size(22.dp))
                Text(stringResource(R.string.shell_review_card), style = DesignType.body)
            }
            IconButton(onClick = onDismiss) {
                Icon(Icons2.of("xmark"), stringResource(R.string.shell_hide_hint), Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun EmptyText(text: String) = Text(text, style = DesignType.subheadline, color = MaterialTheme.colorScheme.onSurfaceVariant)

/** Der Kopf einer Karte, der zur ganzen Liste führt. */
@Composable
private fun HeaderButton(title: String, symbol: String, color: Color, detail: String?, onOpen: () -> Unit) = CardHeader(
    title, symbol, color, Modifier.clip(RoundedCornerShape(10.dp)).clickable(role = Role.Button, onClick = onOpen), detail, showsChevron = true,
)

/** Die Farbe des gezeigten Bereichs, für die Köpfe, die zu seinen Zahlen führen. */
@Composable
@ReadOnlyComposable
private fun areaColor(figures: OverviewFigures): Color = figures.area?.let { itemColor(it.colorHex) } ?: MaterialTheme.colorScheme.primary

// MARK: - Budgetstatus

@Composable
private fun StatusCard(figures: OverviewFigures, onAdjust: () -> Unit) {
    val limited = figures.limit.signum() > 0
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            if (limited) {
                AdaptiveStack(spacing = 16.dp) {
                    StatusFigures(figures, Modifier.fill())
                    StatusRing(figures)
                }
            } else {
                StatusFigures(figures)
                EmptyText(stringResource(R.string.shell_no_monthly_budget))
                if (figures.area != null) {
                    val spoken = stringResource(R.string.overview_set_monthly_budget)
                    TintButton(stringResource(R.string.shell_set_limit), spoken, onAdjust, symbol = "pencil")
                }
            }
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            AdaptiveStack(spacing = 10.dp) {
                if (limited) {
                    LimitValue(figures, Modifier.fill(), onAdjust)
                    StatValue(stringResource(R.string.overview_spent), money(figures.summary.spent), Modifier.fill())
                }
                StatValue(stringResource(R.string.shell_income), money(figures.summary.income), Modifier.fill(), color = DesignColor.income)
            }
        }
    }
}

@Composable
private fun StatusFigures(figures: OverviewFigures, modifier: Modifier = Modifier) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val status = figures.status
    val tone = if (status == MonthlyBudgetStatus.NO_LIMIT) grey else status.color.readable()
    val (title, symbol) = when (status) {
        MonthlyBudgetStatus.NO_LIMIT -> R.string.overview_status_no_budget to "minus.circle.fill"
        MonthlyBudgetStatus.GREEN -> R.string.shell_status_green to "checkmark.circle.fill"
        MonthlyBudgetStatus.ORANGE, MonthlyBudgetStatus.WARNING -> R.string.shell_status_warning to "exclamationmark.triangle.fill"
        MonthlyBudgetStatus.EXHAUSTED -> R.string.shell_status_exhausted to "exclamationmark.triangle.fill"
        MonthlyBudgetStatus.EXCEEDED -> R.string.shell_status_exceeded to "exclamationmark.triangle.fill"
    }
    val (amount, caption) = statusHeadline(figures.limit, figures.summary.spent)
    Column(modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(Icons2.of(symbol), null, Modifier.size(20.dp), tint = tone)
            Text(stringResource(title), style = DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold), color = tone)
        }
        ShrinkingText(money(amount), DesignType.largeTitle.mono.copy(fontWeight = FontWeight.Bold))
        Text(stringResource(caption), style = DesignType.subheadline, color = grey)
        figures.perRemainingDay?.let { perDay ->
            Text(
                if (perDay.signum() > 0) stringResource(R.string.overview_per_remaining_day, money(perDay)) else stringResource(R.string.overview_nothing_left),
                style = DesignType.subheadline.mono, color = grey,
            )
        }
    }
}

/** Der große Betrag ohne Vorzeichen und was er heißt. */
internal fun statusHeadline(limit: BigDecimal, used: BigDecimal): Pair<BigDecimal, Int> = when {
    limit.signum() <= 0 -> used to R.string.overview_spent_this_month
    used > limit -> used - limit to R.string.overview_over_monthly_budget
    else -> limit - used to R.string.overview_still_available
}

@Composable
private fun StatusRing(figures: OverviewFigures) {
    // Am Limit ist der Ring voll; die Zahl geht weiter.
    val share = (figures.summary.spent.toDouble() / figures.limit.toDouble()).coerceAtLeast(0.0)
    val percent = percentText(share)
    val spoken = stringResource(R.string.overview_ring)
    val side = (112.dp * LocalDensity.current.fontScale.coerceAtLeast(1f)).coerceAtMost(170.dp)
    ProgressRing(
        share, figures.status.color, Modifier.size(side).clearAndSetSemantics { contentDescription = spoken; stateDescription = percent }, lineWidth = 12.dp,
    ) { ShrinkingText(percent, DesignType.headline.mono, textAlign = TextAlign.Center) }
}

/** Das Monatsbudget; ein Tipp ändert es. */
@Composable
private fun LimitValue(figures: OverviewFigures, modifier: Modifier, onAdjust: () -> Unit) {
    val title = stringResource(R.string.overview_monthly_budget)
    val value = money(figures.limit)
    if (figures.area == null) {
        StatValue(title, value, modifier)
        return
    }
    val spoken = stringResource(R.string.overview_adjust_monthly_budget)
    val tint = MaterialTheme.colorScheme.primary.readable()
    Column(
        modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(8.dp)).clickable(role = Role.Button, onClick = onAdjust)
            .clearAndSetSemantics { contentDescription = spoken; stateDescription = value },
        verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            ShrinkingText(title, DesignType.caption, Modifier.weight(1f, fill = false), color = tint)
            Icon(Icons2.of("pencil"), null, Modifier.size(14.dp), tint = tint)
        }
        ShrinkingText(value, DesignType.headline.mono)
    }
}

/** Zurückhaltende Kapsel in der Akzentfarbe, wie `.bordered` in iOS. */
@Composable
private fun TintButton(text: String, spoken: String, onClick: () -> Unit, symbol: String? = null) {
    val accent = MaterialTheme.colorScheme.primary
    Surface(
        onClick = onClick, shape = CircleShape, color = accent.copy(alpha = 0.15f), contentColor = accent.readable(),
        modifier = Modifier.semantics { contentDescription = spoken },
    ) {
        Row(
            Modifier.padding(horizontal = 14.dp, vertical = 8.dp).clearAndSetSemantics {},
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (symbol != null) Icon(Icons2.of(symbol), null, Modifier.size(18.dp))
            Text(text, style = DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold), textAlign = TextAlign.Center)
        }
    }
}

// MARK: - Fixkosten

@Composable
private fun FixedCostsCard(figures: OverviewFigures, today: LocalDate, onOpen: () -> Unit, onBook: (FixedCostRow) -> Unit) {
    val due = figures.dueFixedCosts.size
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            HeaderButton(
                stringResource(if (due == 0) R.string.shell_upcoming_fixed else R.string.overview_due_fixed), "calendar.badge.clock", DesignColor.fixedCost,
                if (due == 0) null else stringResource(R.string.overview_due_count, due), onOpen,
            )
            if (figures.fixedCostRows.isEmpty()) EmptyText(stringResource(R.string.shell_no_fixed_month))
            for (row in figures.fixedCostRows) FixedCostLine(row, today) { onBook(row) }
        }
    }
}

@Composable
private fun FixedCostLine(row: FixedCostRow, today: LocalDate, onBook: () -> Unit) {
    val amount = money(row.amount)
    val date = shortDay(row.date)
    val detail = when {
        !row.isDue -> "$amount · ${stringResource(R.string.overview_on_date, date)}"
        row.date == today -> "$amount · ${stringResource(R.string.overview_due_today)}"
        else -> stringResource(R.string.overview_amount_overdue, amount)
    }
    // Der Knopf bringt seinen Rand schon mit.
    AdaptiveStack(Modifier.padding(vertical = if (row.isDue) 0.dp else 4.dp), spacing = 8.dp) {
        Column(Modifier.fill().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(row.cost.title, style = DesignType.body.copy(fontWeight = FontWeight.Medium))
            Text(detail, style = DesignType.caption, color = if (row.isDue) DesignColor.warn.readable() else MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (row.isDue) {
            TintButton(stringResource(R.string.overview_book_on, date), stringResource(R.string.overview_book_spoken, row.cost.title, date), onBook)
        }
    }
}

// MARK: - Budgets

@Composable
private fun BudgetsCard(figures: OverviewFigures, onOpen: () -> Unit, onBudget: (Budget) -> Unit) {
    val count = figures.budgets.size
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            HeaderButton(
                stringResource(R.string.shell_budgets), "chart.pie.fill", areaColor(figures),
                if (count == 0) null else stringResource(R.string.overview_all_count, count), onOpen,
            )
            if (count == 0) EmptyText(stringResource(R.string.shell_no_budgets_created))
            for (budget in figures.tightestBudgets) BudgetLine(budget, figures) { onBudget(budget) }
        }
    }
}

@Composable
private fun BudgetLine(budget: Budget, figures: OverviewFigures, onClick: () -> Unit) {
    val status = figures.status(budget)
    val spent = figures.usage(budget)
    val remaining = figures.limit(budget) - spent
    val text = when {
        status == MonthlyBudgetStatus.NO_LIMIT -> stringResource(R.string.overview_amount_spent, money(spent))
        remaining.signum() < 0 -> stringResource(R.string.overview_amount_over, money(remaining.abs()))
        else -> stringResource(R.string.overview_amount_left, money(remaining))
    }
    // Grau, solange alles gut ist; Farbe nur als Warnung.
    val tone = when (status) {
        MonthlyBudgetStatus.NO_LIMIT, MonthlyBudgetStatus.GREEN -> MaterialTheme.colorScheme.onSurfaceVariant
        else -> status.color.readable()
    }
    Column(
        // Kein Zuschnitt: Runde Ecken schnitten die Enden des Balkens ab.
        Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            IconTile(budget.iconName, itemColor(budget.colorHex), size = 34.dp)
            AdaptiveStack(Modifier.weight(1f), spacing = if (isLargeType()) 2.dp else 8.dp) {
                Text(budget.name, Modifier.fill(), style = DesignType.body.copy(fontWeight = FontWeight.Medium))
                ShrinkingText(text, DesignType.subheadline.mono.copy(fontWeight = FontWeight.SemiBold), color = tone)
            }
        }
        if (status != MonthlyBudgetStatus.NO_LIMIT) ProgressBar(figures.share(budget), status.color)
    }
}

// MARK: - Ausgabenverteilung

/** Ein Eintrag im Ring der Ausgaben und in der Liste dazu. */
internal data class Spending(val name: String, val amount: BigDecimal, val color: Color, val symbol: String = "questionmark")

/** Höchstens [count] Einträge; die kleinsten werden zu einem, damit die Summe stimmt. */
internal fun limitedSpendings(all: List<Spending>, count: Int): List<Spending> {
    if (all.size <= count) return all
    val rest = all.drop(count - 1).fold(BigDecimal.ZERO) { sum, s -> sum + s.amount }
    return all.take(count - 1) + Spending(Texts.s(R.string.shell_other), rest, NeutralGray, "ellipsis")
}

@Composable
private fun DistributionCard(figures: OverviewFigures) {
    val spendings = limitedSpendings(figures.spendings.map { (budget, amount) -> Spending(budget.name, amount, itemColor(budget.colorHex)) }, 4)
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            CardHeader(stringResource(R.string.shell_spending_breakdown), "chart.pie.fill", MaterialTheme.colorScheme.primary)
            if (spendings.isEmpty()) EmptyText(stringResource(R.string.shell_no_budget_expenses)) else SpendingDonut(spendings)
        }
    }
}

/** Ring der Budgets, daneben oder darunter die Beträge; [showsShare] ergänzt Symbol und Anteil (Statistik). */
@Composable
internal fun SpendingDonut(spendings: List<Spending>, showsShare: Boolean = false) {
    val total = spendings.fold(BigDecimal.ZERO) { sum, s -> sum + s.amount }
    val slices = spendings.map { Slice(it.name, it.amount.toDouble(), it.color) }
    val list: @Composable (Modifier) -> Unit = { modifier ->
        Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (spending in spendings) SpendingLine(spending, total, showsShare)
        }
    }
    if (showsShare || isLargeType()) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Donut(slices, 170.dp)
            list(Modifier.fillMaxWidth())
        }
    } else {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(18.dp)) {
            Donut(slices, 116.dp)
            list(Modifier.weight(1f))
        }
    }
}

@Composable
private fun SpendingLine(spending: Spending, total: BigDecimal, showsShare: Boolean) {
    val amount = money(spending.amount)
    val value = if (showsShare && total.signum() > 0) "$amount · ${percentText(spending.amount.toDouble() / total.toDouble())}" else amount
    Row(
        Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(if (showsShare) 10.dp else 8.dp),
    ) {
        if (showsShare) IconTile(spending.symbol, spending.color, size = 26.dp)
        else Box(Modifier.size(8.dp).clip(CircleShape).background(spending.color))
        AdaptiveStack(Modifier.weight(1f), spacing = if (isLargeType()) 2.dp else 8.dp) {
            Text(spending.name, Modifier.fill(), style = DesignType.subheadline)
            ShrinkingText(value, DesignType.subheadline.mono, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

// MARK: - Letzte Buchungen

@Composable
private fun RecentCard(snapshot: Snapshot, figures: OverviewFigures, onOpen: () -> Unit, onTransaction: (Tx) -> Unit) {
    val rows = figures.monthTransactions.take(OverviewTexts.RECENT_COUNT)
    val hint = stringResource(R.string.overview_open_transaction)
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            HeaderButton(stringResource(R.string.overview_recent), "list.bullet", areaColor(figures), stringResource(R.string.overview_all), onOpen)
            if (rows.isEmpty()) EmptyText(stringResource(R.string.shell_no_transactions_month))
            for (t in rows) {
                val budget = snapshot.budget(t.budgetId)
                // Ausgaben bleiben neutral; Rot gehört dem Budgetstatus.
                val (amountColor, symbol) = when (t.type) {
                    TransactionType.EXPENSE -> Color.Unspecified to "arrow.up.right"
                    TransactionType.INCOME -> DesignColor.income to "arrow.down.left"
                    TransactionType.REFUND -> DesignColor.refund to "arrow.uturn.backward"
                }
                val date = shortDay(t.date)
                MoneyRow(
                    symbol = budget?.iconName ?: symbol,
                    color = budget?.let { itemColor(it.colorHex) } ?: if (t.type == TransactionType.EXPENSE) NeutralGray else amountColor,
                    title = t.title, subtitle = if (budget != null) "${budget.name} · $date" else date,
                    amount = money(t.signed), amountColor = amountColor,
                    modifier = Modifier.clip(RoundedCornerShape(10.dp)).clickable(onClickLabel = hint, role = Role.Button) { onTransaction(t) },
                )
            }
        }
    }
}

// MARK: - Sparen

@Composable
private fun SavingsCard(figures: OverviewFigures, onOpen: () -> Unit) {
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            HeaderButton(
                stringResource(R.string.shell_savings), "banknote.fill", DesignColor.saving, if (figures.hasGoals) money(figures.saved) else null, onOpen,
            )
            if (!figures.hasGoals) EmptyText(stringResource(R.string.shell_no_goals_or_reserves))
            for (goal in figures.nextGoals) {
                Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    AdaptiveStack(spacing = if (isLargeType()) 2.dp else 8.dp) {
                        Text(goal.name, Modifier.fill(), style = DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold))
                        Text(percentText(goal.progress), style = DesignType.subheadline.mono, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    ProgressBar(goal.progress, DesignColor.saving)
                }
            }
        }
    }
}

// MARK: - Statistik

@Composable
private fun StatisticsCard(figures: OverviewFigures, pro: Boolean, onOpen: () -> Unit) {
    val accent = MaterialTheme.colorScheme.primary
    DesignCard(onClick = onOpen) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            CardHeader(stringResource(R.string.overview_statistics), "chart.xyaxis.line", accent, detail = if (pro) null else "PRO", showsChevron = true)
            EmptyText(stringResource(R.string.overview_statistics_text))
            // Zahlen gehören zu Pro, auch die kleinen. Ohne Ausgaben wäre das Diagramm eine leere Fläche.
            if (pro && AnalyticsMonth.hasSpending(figures.history)) {
                val format = Texts.formatter(R.string.shell_fmt_month_short)
                BarChart(
                    figures.history.map { BarGroup(format.format(it.month), it.spent.toDouble(), if (it.month == figures.month) accent else accent.copy(alpha = 0.4f)) },
                    height = 90.dp, description = stringResource(R.string.overview_history_spoken),
                )
            }
        }
    }
}
