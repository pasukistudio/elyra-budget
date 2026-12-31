package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.DueFixedCost
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.FixedCostFigures
import de.pasukistudio.elyrabudget.data.InstallmentSchedule
import de.pasukistudio.elyrabudget.data.InstallmentText
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.activeGoal
import de.pasukistudio.elyrabudget.data.fixedCostsInDisplayOrder
import de.pasukistudio.elyrabudget.data.plannedPayments
import java.time.LocalDate

// MARK: - Fixkosten

/** Zahlen, Fälliges, Ratenzahlungen und die übrigen Fixkosten, wie `FixedCostsView` in iOS. */
@Composable
fun FixedCostsScreen(
    snapshot: Snapshot, repo: Repository, selected: String?, onEdit: (Editor) -> Unit, header: @Composable () -> Unit = {},
    /** Die IDs der eben von Hand gebuchten Termine, etwa um sie zurückzunehmen. */
    onBooked: (List<String>) -> Unit = {},
) {
    val today = LocalDate.now()
    val figures = remember(snapshot, selected, today) {
        val costs = fixedCostsInDisplayOrder(snapshot.fixedCosts.filter { selected == null || it.householdId == selected })
        if (costs.isEmpty()) null else FixedCostFigures(costs, snapshot.transactions, repo.pendingManualBookings(today), today)
    }
    // Nach ID, damit offene Blätter den neuesten Stand zeigen.
    var historyFor by remember { mutableStateOf<String?>(null) }
    var payingFor by remember { mutableStateOf<String?>(null) }
    var deleting by remember { mutableStateOf<FixedCost?>(null) }
    val openRow = remember { mutableStateOf<String?>(null) }
    fun cost(id: String?) = snapshot.fixedCosts.firstOrNull { it.id == id }
    deleting?.let { cost ->
        ConfirmDialog(
            stringResource(R.string.shell_delete_fixed_title), fixedCostDeletionText(cost.title), stringResource(R.string.shell_delete),
            destructive = true, onDismiss = { deleting = null },
        ) { repo.deleteFixedCost(cost.id) }
    }
    cost(historyFor)?.let { cost -> FixedCostHistorySheet(snapshot, cost, { payingFor = cost.id }) { historyFor = null } }
    cost(payingFor)?.let { SpecialPaymentEditor(it, snapshot, repo) { payingFor = null } }

    val addButton: @Composable () -> Unit = {
        DesignButton(stringResource(R.string.plan_add_fixed_cost), { onEdit(Editor.Fixed(null, selected)) }, Modifier.fillMaxWidth(), symbol = "plus")
    }
    if (figures == null) {
        EmptyPlanPage(header, "calendar.badge.clock", stringResource(R.string.shell_no_fixed_yet), stringResource(R.string.shell_fixed_empty_text), addButton)
        return
    }

    @Composable
    fun CostActions(cost: FixedCost, content: @Composable () -> Unit) {
        val edit = PlanAction(stringResource(R.string.shell_edit), "pencil") { onEdit(Editor.Fixed(cost, null)) }
        val delete = PlanAction(stringResource(R.string.shell_delete), "trash", destructive = true) { deleting = cost }
        val history = PlanAction(stringResource(R.string.shell_show_history), "clock.arrow.circlepath") { historyFor = cost.id }
        // Ein zweites aktives Sparziel gibt es nicht: Das vorhandene öffnet sich zum Bearbeiten.
        val goal = snapshot.activeGoal(cost)
        val saving = if (cost.isInstallment) null else PlanAction(
            stringResource(if (goal != null) R.string.editors_edit_goal else R.string.shell_create_goal), "banknote",
        ) { onEdit(if (goal != null) Editor.Saving(goal, null) else Editor.Saving(null, null, cost)) }
        ActionRow(
            cost.id, openRow, listOfNotNull(edit, history, saving, delete), swipe = listOf(delete, edit), onClick = edit.run,
            clickLabel = stringResource(if (cost.isInstallment) R.string.plan_edit_installment else R.string.plan_edit_fixed_cost), content = content,
        )
    }

    @Composable
    fun CostSection(title: String, costs: List<FixedCost>) {
        Column(Modifier.designContentWidth().padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            SectionTitle(title)
            DesignCard(padding = 0.dp) {
                costs.forEachIndexed { index, cost ->
                    if (index > 0) HorizontalDivider(Modifier.padding(start = 60.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                    CostActions(cost) { FixedCostRow(cost, snapshot.budget(cost.budgetId)?.iconName ?: "calendar.badge.clock", figures, today) }
                }
            }
        }
    }

    val list = rememberLazyListState()
    CloseRowOnScroll(list, openRow)
    LazyColumn(
        Modifier.fillMaxSize(), list, contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = barSpace),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item(key = "header") { header() }
        item(key = "summary") {
            DesignCard {
                AdaptiveStack {
                    StatValue(stringResource(R.string.shell_monthly), money(figures.monthly), Modifier.fill(), DesignColor.fixedCost)
                    StatValue(stringResource(R.string.plan_next_twelve_months), money(figures.yearly), Modifier.fill())
                }
            }
        }
        if (figures.due.isNotEmpty()) item(key = "due") {
            Column(Modifier.designContentWidth().padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                SectionTitle(stringResource(R.string.shell_due), trailing = figures.due.size.toString())
                DueCard(
                    figures.due, openRow, today, onSkip = { repo.skipFixedCost(it.cost, it.date) },
                    onBook = { items -> repo.bookFixedCostsNow(items.map { it.cost to it.date }).let { if (it.isNotEmpty()) onBooked(it) } },
                )
            }
        }
        if (figures.plans.isNotEmpty()) item(key = "plans") {
            SectionTitle(
                stringResource(R.string.plan_installments), Modifier.designContentWidth().padding(top = 8.dp),
                trailing = stringResource(R.string.editors_status_open, money(figures.openInPlans)),
            )
        }
        items(figures.plans, key = { it.id }) { cost ->
            DesignCard(padding = 0.dp) {
                CostActions(cost) {
                    InstallmentCard(cost, snapshot.budget(cost.budgetId)?.iconName ?: "creditcard", figures, today) { payingFor = cost.id }
                }
            }
        }
        if (figures.active.isNotEmpty()) item(key = "active") { CostSection(stringResource(R.string.shell_active), figures.active) }
        if (figures.paused.isNotEmpty()) item(key = "paused") { CostSection(stringResource(R.string.shell_paused), figures.paused) }
        if (figures.paidOff.isNotEmpty()) item(key = "paidOff") { CostSection(stringResource(R.string.shell_paid_off), figures.paidOff) }
        item(key = "add") { Box(Modifier.designContentWidth()) { addButton() } }
    }
}

/** Was auf die Buchung von Hand wartet. „Überspringen“ steht im Menü per Langdruck. */
@Composable
private fun DueCard(
    items: List<DueFixedCost>, openRow: MutableState<String?>, today: LocalDate, onSkip: (DueFixedCost) -> Unit, onBook: (List<DueFixedCost>) -> Unit,
) {
    val skip = stringResource(R.string.shell_skip)
    DesignCard(padding = 0.dp) {
        Column(Modifier.padding(vertical = 6.dp)) {
            for (item in items) {
                ActionRow("due-${item.cost.id}-${item.date}", openRow, listOf(PlanAction(skip, "arrow.right.circle") { onSkip(item) })) {
                    AdaptiveStack(Modifier.padding(horizontal = 16.dp, vertical = 6.dp), spacing = 8.dp) {
                        Column(Modifier.fill().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(item.cost.title, style = DesignType.body.copy(fontWeight = FontWeight.Medium))
                            Text(dueDetail(item, today), style = DesignType.caption, color = DesignColor.warn.readable())
                        }
                        val button = stringResource(R.string.plan_book_on, dueDateText(item.date, today))
                        CapsuleButton(button, { onBook(listOf(item)) }, label = "$button, ${item.cost.title}")
                    }
                }
            }
            if (items.size > 1) {
                HorizontalDivider(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                TextButton(onClick = { onBook(items) }, Modifier.fillMaxWidth()) {
                    Text(
                        stringResource(R.string.plan_book_all), style = DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold),
                        color = MaterialTheme.colorScheme.primary.readable(),
                    )
                }
            }
        }
    }
}

internal fun dueDetail(item: DueFixedCost, today: LocalDate): String =
    Texts.s(if (item.date < today) R.string.editors_overdue_line else R.string.plan_due_today, money(item.amount))

/** Eine Fixkoste in der Liste. Pausierte und abbezahlte Ratenzahlungen behalten ihren Balken. */
@Composable
private fun FixedCostRow(cost: FixedCost, symbol: String, figures: FixedCostFigures, today: LocalDate) {
    val plan = figures.schedule(cost)
    Column(
        Modifier.padding(horizontal = 14.dp, vertical = 10.dp).alpha(if (cost.isCurrentlyPaused(today)) 0.6f else 1f),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        MoneyRow(
            symbol, DesignColor.fixedCost, cost.title, fixedCostSubtitle(cost, plan, figures.nextDate(cost), today), money(figures.amount(cost)),
            // Fälliges steht schon orange darüber; rot ist nur zu viel Gezahltes.
            subtitleColor = if (plan != null && plan.overpaid.signum() > 0) DesignColor.over.readable() else Color.Unspecified,
        )
        if (plan != null) ProgressBar(InstallmentText.progress(plan), DesignColor.fixedCost)
    }
}

/** „Monatlich · 1. Dez. · überfällig“. */
internal fun fixedCostSubtitle(cost: FixedCost, plan: InstallmentSchedule?, next: LocalDate?, today: LocalDate): String = listOfNotNull(
    plan?.let { InstallmentText.status(it, ::money) } ?: cost.frequency.title,
    cost.schedule.title.takeIf { plan == null && cost.schedule != Schedule.FIXED_DAY },
    next?.let { dueLine(it, today).first },
).joinToString(" · ")

/**
 * Termine ohne Doppelte, neueste zuerst. Bewusst über `toList()`: `SortedSet.reversed()` gibt es erst ab Android 15,
 * die App läuft ab Android 8.
 */
internal fun historyDates(booked: Collection<LocalDate>, scheduled: Collection<LocalDate>): List<LocalDate> =
    (booked + scheduled).toSortedSet().toList().reversed()

/** Alle gebuchten und geplanten Termine einer Fixkost, neueste zuerst; bei einer Ratenzahlung mit ihrem Stand. */
@Composable
private fun FixedCostHistorySheet(snapshot: Snapshot, cost: FixedCost, onSpecialPayment: () -> Unit, onClose: () -> Unit) {
    val today = LocalDate.now()
    val plan = InstallmentSchedule.of(cost, snapshot.transactions)
    val own = snapshot.transactions.filter { it.fixedCostId.equals(cost.id, ignoreCase = true) }
    val booked = own.filter { it.fixedCostOccurrence != null }.associateBy { it.fixedCostOccurrence!! }
    // Eine Ratenzahlung hat nach der letzten Rate keinen Termin mehr.
    val next = if (plan != null) plan.upcoming.firstOrNull { it.date > today }?.date else cost.nextDue(today.plusDays(1), booked.keys)
    val scheduled = cost.plannedPayments(next ?: today, snapshot.transactions).associate { it.date to it.amount }
    val dates = historyDates(booked.keys, scheduled.keys)
    val special = if (plan == null) emptyList() else own.filter { it.fixedCostOccurrence == null }.sortedByDescending { it.date }
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    AppSheet(onClose, full = true) { dismiss ->
        SheetHeader(cost.title, onClose = null, onConfirm = dismiss, confirmTitle = stringResource(R.string.shell_done))
        if (dates.isEmpty() && plan == null) {
            EmptyNotice(
                "clock.arrow.circlepath", stringResource(R.string.plan_no_occurrences), stringResource(R.string.shell_history_empty),
                Modifier.padding(horizontal = 24.dp, vertical = 80.dp),
            )
            return@AppSheet
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp)) {
            if (plan != null) item { InstallmentSummary(cost, plan, onSpecialPayment, Modifier.padding(bottom = 20.dp)) }
            if (special.isNotEmpty()) item {
                Box(Modifier.padding(bottom = 20.dp)) {
                    FormSection(stringResource(R.string.editors_special_payments)) {
                        special.forEachIndexed { index, payment ->
                            if (index > 0) FormDivider()
                            FormRow(day(payment.date)) { Text(money(payment.amount), style = DesignType.body.mono, color = grey) }
                        }
                    }
                }
            }
            itemsIndexed(dates) { index, date ->
                val top = if (index == 0) 24.dp else 0.dp
                val bottom = if (index == dates.lastIndex) 24.dp else 0.dp
                Surface(shape = RoundedCornerShape(top, top, bottom, bottom), color = MaterialTheme.colorScheme.surfaceContainer) {
                    Column {
                        if (index > 0) HorizontalDivider(Modifier.padding(start = 52.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                        val tx = booked[date]
                        val due = tx == null && date <= today && !cost.automatic
                        val status = when {
                            tx != null -> when (tx.fixedCostAutomatic) {
                                true -> R.string.shell_booked_automatically
                                false -> R.string.shell_booked_manually
                                null -> R.string.shell_booked
                            }
                            due -> R.string.shell_due_manual_pending
                            else -> R.string.shell_scheduled
                        }
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp).semantics(mergeDescendants = true) {},
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(
                                Icons2.of(if (tx != null) "checkmark.circle.fill" else if (due) "exclamationmark.circle.fill" else "calendar"), null,
                                Modifier.size(24.dp), tint = if (tx != null) DesignColor.ok else if (due) DesignColor.warn else grey,
                            )
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(day(date), style = DesignType.headline)
                                Text(stringResource(status), style = DesignType.subheadline, color = grey)
                            }
                            Text(
                                money(tx?.amount ?: scheduled[date] ?: cost.amount), style = DesignType.headline.mono,
                                color = if (tx == null) grey else Color.Unspecified,
                            )
                        }
                    }
                }
            }
        }
    }
}
