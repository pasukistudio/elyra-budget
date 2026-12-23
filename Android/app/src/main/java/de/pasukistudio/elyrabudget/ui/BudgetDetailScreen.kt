package de.pasukistudio.elyrabudget.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.BudgetMonthFigures
import de.pasukistudio.elyrabudget.data.DayBudget
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.impact
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth

/** Was ein Budget in den Monaten bis [endingAt] trug, älteste zuerst (iOS `BudgetMonthAmount.history`). */
internal fun budgetHistory(budget: Budget, transactions: List<Tx>, endingAt: YearMonth, count: Int = 4): List<Pair<YearMonth, BigDecimal>> {
    val used = transactions.filter { it.budgetId == budget.id }.groupBy { YearMonth.from(it.date) }
    return (count - 1 downTo 0).map { back ->
        val month = endingAt.minusMonths(back.toLong())
        month to used[month].orEmpty().fold(BigDecimal.ZERO) { sum, t -> sum + budget.impact(t) }
    }
}

/** Zweite Zeile einer Buchung: „Budget · [Art ·] Datum“, bei Aufgerundetem mit Original (iOS `BudgetTransactionRowView`). */
internal fun budgetBookingSubtitle(budget: Budget, t: Tx, today: LocalDate = LocalDate.now()): String {
    val line = listOfNotNull(budget.name, t.type.title.takeIf { t.type != TransactionType.EXPENSE }, dueDateText(t.date, today)).joinToString(" · ")
    return t.roundUpOriginal?.let { "$line\n${roundUpLine(it, t.amount, ::money)}" } ?: line
}

// MARK: - Budget-Detail

/** Ein Budget im Monat, der auf der Seite davor gewählt ist (iOS `BudgetDetailView`). */
@Composable
fun BudgetDetailScreen(
    snapshot: Snapshot, budget: Budget, month: YearMonth, onEdit: (Editor) -> Unit, onBack: () -> Unit, onDelete: (String) -> Unit = {},
) {
    BackHandler(onBack = onBack)
    // Im Editor gelöscht: Die Seite führt zurück, auch wenn frühere Monate das Budget behalten.
    val wasHidden = remember(budget.id) { budget.isHidden }
    LaunchedEffect(budget.isHidden) { if (budget.isHidden && !wasHidden) onBack() }
    var deleting by remember { mutableStateOf<Tx?>(null) }
    deleting?.let { tx ->
        ConfirmDialog(
            stringResource(R.string.shell_delete_transaction_title), transactionDeletionText(tx.title, tx.hasReceipt, tx.hasLinkedContribution),
            stringResource(R.string.shell_delete), { deleting = null }, destructive = true,
        ) { onDelete(tx.id) }
    }
    val rows = remember(snapshot, budget.id, month) {
        snapshot.transactions.filter { it.budgetId == budget.id && YearMonth.from(it.date) == month }
            .sortedWith(compareByDescending<Tx> { it.bookedAt }.thenByDescending { it.createdAt })
    }
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            RoundBarButton(stringResource(R.string.shell_back), onBack) { BarIcon("chevron.backward") }
            ShrinkingText(budget.name, DesignType.headline, Modifier.weight(1f).semantics { heading() }, textAlign = TextAlign.Center)
            RoundBarButton(stringResource(R.string.budgets_edit), { onEdit(Editor.BudgetItem(budget, null)) }) { BarIcon("pencil") }
        }
        LazyColumn(
            Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = barSpace),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Der laufende Monat braucht keinen Namen.
            if (month != YearMonth.now()) item {
                Text(monthTitle(month), Modifier.designContentWidth(), style = DesignType.subheadline, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            item { SummaryCard(snapshot, budget, budget.limitIn(month), BudgetMonthFigures.of(budget, rows)) }
            item { HistoryCard(snapshot, budget, month) }
            item {
                Column(Modifier.designContentWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle(OverviewTexts.BUDGET_BOOKINGS, trailing = rows.size.toString())
                    DesignCard(padding = if (rows.isEmpty()) 16.dp else 0.dp) {
                        if (rows.isEmpty()) Text(OverviewTexts.BUDGET_NO_BOOKINGS, style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        rows.forEachIndexed { index, t ->
                            if (index > 0) HorizontalDivider(Modifier.padding(start = 60.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                            BookingRow(budget, t, onEdit = { onEdit(Editor.Transaction(t, null)) }, onDelete = { deleting = t })
                        }
                    }
                }
            }
            item {
                DesignButton(
                    stringResource(R.string.shell_new_transaction),
                    { onEdit(Editor.Transaction(null, budget.householdId, budget.id, day = DayBudget.bookingDate(month))) },
                    Modifier.designContentWidth(), symbol = "plus",
                )
            }
        }
    }
}

/** Ring mit dem Rest, der Stand in Worten und die Zahlen dahinter. */
@Composable
private fun SummaryCard(snapshot: Snapshot, budget: Budget, limit: BigDecimal, figures: BudgetMonthFigures) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val used = figures.occupied
    val status = snapshot.statusOf(used, limit, budget.householdId)
    DesignCard {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            if (limit.signum() > 0) {
                val rest = limit - used
                val side = (190.dp * LocalDensity.current.fontScale).coerceIn(160.dp, 260.dp)
                ProgressRing(shareOf(used, limit), status.color, Modifier.size(side).semantics(mergeDescendants = true) {}, lineWidth = 16.dp) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        ShrinkingText(money(rest.abs()), DesignType.title2.copy(fontWeight = FontWeight.Bold).mono)
                        ShrinkingText(stringResource(if (rest.signum() >= 0) R.string.budgets_ring_left else R.string.budgets_ring_over), DesignType.caption, color = grey)
                    }
                }
                Text(
                    stringResource(R.string.budgets_used_of_long, money(used), money(limit)),
                    style = DesignType.subheadline.mono, color = grey, textAlign = TextAlign.Center,
                )
            }
            StatusBadge(budgetStateText(status), color = status.color)
            Divider()
            AdaptiveStack {
                StatValue(OverviewTexts.BUDGET_EXPENSES, money(figures.countedExpenses), Modifier.fill())
                StatValue(
                    stringResource(R.string.shell_refunds), money(figures.refunds), Modifier.fill(),
                    color = if (figures.refunds.signum() > 0) DesignColor.refund else Color.Unspecified,
                )
                StatValue(stringResource(R.string.budgets_used), money(used), Modifier.fill(), color = if (used.signum() < 0) DesignColor.ok else Color.Unspecified)
            }
            if (figures.notCounted.signum() > 0) {
                Text(stringResource(R.string.shell_not_counted, money(figures.notCounted)), Modifier.fillMaxWidth(), style = DesignType.caption, color = grey)
            }
        }
    }
}

/** Balken der Monate bis zum gewählten, mit dem Limit jedes Monats als Linie. */
@Composable
private fun HistoryCard(snapshot: Snapshot, budget: Budget, month: YearMonth) {
    val history = remember(snapshot, budget, month) { budgetHistory(budget, snapshot.transactions, month) }
    val limits = history.map { (each, _) -> budget.limitIn(each) }
    val common = commonLimit(limits)
    val accent = MaterialTheme.colorScheme.primary
    val format = Texts.formatter(R.string.shell_fmt_month_short)
    val height = (160.dp * LocalDensity.current.fontScale).coerceIn(160.dp, 260.dp)
    val limitLabel = stringResource(R.string.budgets_limit)
    val spoken = history.mapIndexed { index, (each, used) ->
        val line = stringResource(R.string.budgets_chart_month, monthTitle(each), money(used))
        // Verschiedene Limits stehen je Monat dabei.
        if (common == null && limits[index].signum() > 0) "$line, $limitLabel: ${money(limits[index])}" else line
    }.joinToString(", ")
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.budgets_recent_months), Modifier.semantics { heading() }, style = DesignType.headline)
            BarChart(
                history.mapIndexed { index, (each, used) ->
                    val limit = limits[index]
                    BarGroup(
                        format.format(each), used.toDouble().coerceAtLeast(0.0),
                        if (limit.signum() > 0) snapshot.statusOf(used, limit, budget.householdId).color else accent,
                    ).copy(mark = limit.takeIf { common == null && it.signum() > 0 }?.toDouble())
                },
                height, description = spoken, barShare = 0.45f, showsAxis = true,
                line = common?.let { ChartLine(it.toDouble(), limitLabel) },
            )
        }
    }
}

/** Das Limit, wenn jeder gezeigte Monat dasselbe hat; sonst zeigt jeder seines. */
internal fun commonLimit(limits: List<BigDecimal>): BigDecimal? =
    limits.firstOrNull()?.takeIf { first -> first.signum() > 0 && limits.all { it.compareTo(first) == 0 } }

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun BookingRow(budget: Budget, t: Tx, onEdit: () -> Unit, onDelete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val sign = if (t.signed.signum() > 0) "+" else ""
    Box {
        Box(Modifier.combinedClickable(onLongClick = { menu = true }, onClick = onEdit).padding(horizontal = 14.dp, vertical = 10.dp)) {
            MoneyRow(
                budget.iconName, itemColor(budget.colorHex), t.title, budgetBookingSubtitle(budget, t), sign + money(t.signed),
                amountColor = when (t.type) {
                    TransactionType.EXPENSE -> Color.Unspecified
                    TransactionType.INCOME -> DesignColor.income
                    TransactionType.REFUND -> DesignColor.refund
                },
            )
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            MenuAction(stringResource(R.string.shell_edit), "pencil") { menu = false; onEdit() }
            HorizontalDivider()
            DestructiveAction(stringResource(R.string.shell_delete)) { menu = false; onDelete() }
        }
    }
}
