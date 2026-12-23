package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
import de.pasukistudio.elyrabudget.data.Snapshot
import java.math.BigDecimal
import java.time.YearMonth

/** Der Stand eines Budgets oder einer Summe, mit den Schwellen des Bereichs (iOS `MonthlyBudgetStatus.of`). */
internal fun Snapshot.statusOf(used: BigDecimal, limit: BigDecimal, household: String?): MonthlyBudgetStatus {
    val area = household(household)
    return MonthlyBudgetStatus.resolve(used, limit, (area?.greenThreshold ?: 70) / 100.0, (area?.orangeThreshold ?: 100) / 100.0)
}

/** Anteil am Limit, ohne Limit 0. */
internal fun shareOf(used: BigDecimal, limit: BigDecimal): Double = if (limit.signum() > 0) used.toDouble() / limit.toDouble() else 0.0

/** Summen der Karte über den Budgets: Nur solche mit Limit zählen, damit „verwendet“ ein Teil von „verplant“ ist. */
internal data class PlanFigures(val planned: BigDecimal, val used: BigDecimal) {
    companion object {
        fun of(rows: List<Pair<BigDecimal, BigDecimal>>): PlanFigures = rows.filter { it.first.signum() > 0 }
            .fold(PlanFigures(BigDecimal.ZERO, BigDecimal.ZERO)) { sum, (limit, spent) -> PlanFigures(sum.planned + limit, sum.used + spent) }
    }
}

/** Der Betrag des Limits in der Währung seines Bereichs, sonst „Kein Limit“. */
internal fun limitText(snapshot: Snapshot, budget: Budget): String =
    if (budget.limit.signum() > 0) Currencies.format(budget.limit, snapshot.household(budget.householdId)?.currency)
    else Texts.s(R.string.budgets_no_limit)

// MARK: - Budgets

/** Die Budgets des gewählten Monats (iOS `BudgetsView`), in früheren Monaten auch beendete und gelöschte. */
@Composable
fun BudgetsScreen(
    snapshot: Snapshot, selected: String?, month: YearMonth, onEdit: (Editor) -> Unit,
    onOpen: (Budget) -> Unit = { onEdit(Editor.BudgetItem(it, null)) },
    onReorder: (List<String>) -> Unit = {}, sorting: Boolean = false, onSorting: (Boolean) -> Unit = {},
    onArchive: (String) -> Unit = {}, onDelete: (String) -> Unit = {},
    /** Beim Öffnen der Seite: räumt gelöschte Budgets weg, auf die nichts mehr zeigt. */
    onShown: () -> Unit = {},
) {
    LaunchedEffect(Unit) { onShown() }
    var archiving by remember { mutableStateOf<Budget?>(null) }
    var deleting by remember { mutableStateOf<Budget?>(null) }
    if (sorting) {
        val active = snapshot.budgets.filter { (selected == null || it.householdId == selected) && !it.isArchived }
        ManagePage(
            stringResource(R.string.shell_manage_budgets),
            listOf(null to active.map { ManageItem(it.id, it.name, limitText(snapshot, it), it.iconName, it.colorHex) }),
            stringResource(R.string.shell_no_budgets), stringResource(R.string.budgets_manage_empty_text),
            onSave = onReorder, onClose = { onSorting(false) },
            actions = ManageActions(
                edit = { id -> snapshot.budget(id)?.let { onEdit(Editor.BudgetItem(it, null)) } },
                archive = onArchive, delete = onDelete,
                deleteQuestion = { item -> Texts.s(R.string.shell_delete_budget_title) to snapshot.budget(item.id)?.let { budgetDeletionText(snapshot, it) }.orEmpty() },
                archiveQuestion = { item -> Texts.s(R.string.budgets_archive_title) to snapshot.budget(item.id)?.let { budgetArchiveText(snapshot, it) }.orEmpty() },
            ),
            footer = stringResource(R.string.budgets_manage_footer), emptySymbol = "chart.pie", onMove = onReorder,
        )
    }
    archiving?.let { budget ->
        ConfirmDialog(
            stringResource(R.string.budgets_archive_title), budgetArchiveText(snapshot, budget), stringResource(R.string.shell_archive_action),
            { archiving = null },
        ) { onArchive(budget.id) }
    }
    deleting?.let { budget ->
        ConfirmDialog(
            stringResource(R.string.shell_delete_budget_title), budgetDeletionText(snapshot, budget), stringResource(R.string.shell_delete),
            { deleting = null }, destructive = true,
        ) { onDelete(budget.id) }
    }

    val visible = remember(snapshot, selected, month) { snapshot.budgetsIn(month, selected) }
    val create = { onEdit(Editor.BudgetItem(null, selected)) }
    if (visible.isEmpty()) {
        EmptyPage(
            "chart.pie", stringResource(R.string.shell_no_budgets_yet), stringResource(R.string.budgets_empty_text), Modifier.padding(bottom = barSpace),
        ) { DesignButton(stringResource(R.string.shell_create_budget), create, Modifier.padding(top = 12.dp).fillMaxWidth(), symbol = "plus") }
        return
    }
    val spent = remember(snapshot, visible, month) { visible.associate { it.id to snapshot.budgetUsage(it.id, month) } }
    LazyColumn(
        Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = barSpace),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item(key = "plan") { PlanCard(snapshot, selected, month, visible, spent, onEdit) }
        items(visible, key = { it.id }) { budget ->
            BudgetCard(
                snapshot, budget, budget.limitIn(month), spent[budget.id] ?: BigDecimal.ZERO, showsArea = selected == null, onOpen = { onOpen(budget) },
                onEdit = { onEdit(Editor.BudgetItem(budget, null)) }, onArchive = { archiving = budget }, onDelete = { deleting = budget },
            )
        }
        item(key = "buttons") {
            Column(Modifier.designContentWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                DesignButton(stringResource(R.string.shell_create_budget), create, Modifier.fillMaxWidth(), symbol = "plus")
                if (visible.size > 1) {
                    DesignButton(stringResource(R.string.budgets_change_order), { onSorting(true) }, Modifier.fillMaxWidth(), symbol = "arrow.up.arrow.down")
                }
            }
        }
    }
}

/** Summe der Limits, was davon verwendet ist, und der Weg zum Monatsbudget. */
@Composable
private fun PlanCard(
    snapshot: Snapshot, selected: String?, month: YearMonth, budgets: List<Budget>, spent: Map<String, BigDecimal>, onEdit: (Editor) -> Unit,
) {
    val area = snapshot.household(selected)
    val currency = LocalCurrency.current
    // Nie über Währungen hinweg addieren.
    val figures = PlanFigures.of(
        budgets.filter { selected != null || snapshot.household(it.householdId)?.currency == currency }
            .map { it.limitIn(month) to (spent[it.id] ?: BigDecimal.ZERO) },
    )
    val planned = figures.planned.signum() > 0
    if (!planned && area == null) return
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (planned) {
                AdaptiveStack {
                    StatValue(stringResource(R.string.budgets_planned), money(figures.planned), Modifier.fill())
                    StatValue(stringResource(R.string.budgets_planned_used), money(figures.used), Modifier.fill())
                }
                ProgressBar(shareOf(figures.used, figures.planned), snapshot.statusOf(figures.used, figures.planned, selected).color)
            }
            if (area != null) {
                if (planned) Divider()
                val limit = snapshot.effectiveMonthlyBudget(area, month)
                AdaptiveStack(
                    Modifier.heightIn(min = 44.dp).clickable(role = Role.Button) { onEdit(Editor.MonthlyBudget(area, month)) }, spacing = 4.dp,
                ) {
                    Text(
                        stringResource(if (limit.signum() > 0) R.string.budgets_adjust_monthly else R.string.budgets_set_monthly), Modifier.fill(),
                        style = DesignType.subheadline,
                    )
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        if (limit.signum() > 0) Text(money(limit), style = DesignType.subheadline.mono, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Chevron()
                    }
                }
            }
        }
    }
}

/** Ein Budget mit Verbrauch und Rest; Tippen öffnet es, langes Drücken das Menü. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun BudgetCard(
    snapshot: Snapshot, budget: Budget,
    /** Das Limit des gezeigten Monats. */
    limit: BigDecimal, spent: BigDecimal, showsArea: Boolean,
    onOpen: () -> Unit, onEdit: () -> Unit, onArchive: () -> Unit, onDelete: () -> Unit,
) {
    var menu by remember { mutableStateOf(false) }
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val limited = limit.signum() > 0
    val status = snapshot.statusOf(spent, limit, budget.householdId)
    val state = stringResource(R.string.budgets_spoken_state, usedPercent(spent, limit), budgetStateText(status))
    val editLabel = stringResource(R.string.budgets_edit)
    val archiveLabel = stringResource(R.string.budgets_archive)
    val deleteLabel = stringResource(R.string.budgets_delete)
    Box(Modifier.designContentWidth()) {
        DesignCard(
            Modifier.clip(RoundedCornerShape(24.dp))
                .combinedClickable(role = Role.Button, onLongClick = { menu = true }, onClick = onOpen)
                .semantics {
                    if (limited) stateDescription = state
                    customActions = listOfNotNull(
                        CustomAccessibilityAction(editLabel) { onEdit(); true },
                        CustomAccessibilityAction(archiveLabel) { onArchive(); true }.takeIf { !budget.isArchived },
                        CustomAccessibilityAction(deleteLabel) { onDelete(); true },
                    )
                },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    IconTile(budget.iconName, itemColor(budget.colorHex), size = 40.dp)
                    AdaptiveStack(Modifier.weight(1f), spacing = if (isLargeType()) 2.dp else 8.dp) {
                        Column(Modifier.fill(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(budget.name, style = DesignType.body.copy(fontWeight = FontWeight.Medium))
                            if (showsArea) Text(snapshot.householdName(budget.householdId), style = DesignType.caption, color = grey)
                            Text(
                                if (limited) stringResource(R.string.budgets_used_of, money(spent), money(limit)) else stringResource(R.string.budgets_spent, money(spent)),
                                style = DesignType.caption.mono, color = grey,
                            )
                        }
                        if (limited) {
                            val rest = limit - spent
                            ShrinkingText(
                                stringResource(if (rest.signum() >= 0) R.string.budgets_left else R.string.budgets_over, money(rest.abs())),
                                DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold).mono,
                                color = if (status == MonthlyBudgetStatus.GREEN) grey else status.color.readable(),
                            )
                        } else Text(stringResource(R.string.budgets_no_limit), style = DesignType.subheadline, color = grey)
                    }
                }
                if (limited) ProgressBar(shareOf(spent, limit), status.color)
            }
        }
        RemovalMenu(menu, { menu = false }, onEdit, onArchive.takeIf { !budget.isArchived }, onDelete)
    }
}
