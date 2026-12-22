package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.SavingsFigures
import de.pasukistudio.elyrabudget.data.Snapshot

// MARK: - Sparen

/** Sparziele und freie Rücklagen als Karten, wie `SavingsView` in iOS. Es gilt immer der Stand von jetzt. */
@Composable
fun SavingsScreen(
    snapshot: Snapshot, selected: String?, onEdit: (Editor) -> Unit,
    onOpen: (String) -> Unit = { id -> snapshot.goal(id)?.let { onEdit(Editor.Contribution(it)) } },
    onReorder: (List<String>) -> Unit = {}, sorting: Boolean = false, onSorting: (Boolean) -> Unit = {},
    onArchive: (String) -> Unit = {}, onDelete: (String) -> Unit = {},
    /** Steht oben im rollenden Inhalt. */
    header: @Composable () -> Unit = {},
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
    var archiving by remember { mutableStateOf<Goal?>(null) }
    var deleting by remember { mutableStateOf<Goal?>(null) }
    archiving?.let { ArchiveGoalDialog(it, { archiving = null }) { onArchive(it.id) } }
    deleting?.let { DeleteGoalDialog(it, { deleting = null }) { onDelete(it.id) } }
    val addButtons: @Composable () -> Unit = {
        AdaptiveStack {
            DesignButton(stringResource(R.string.shell_goal), { onEdit(Editor.Saving(null, selected, null, false)) }, Modifier.fill(), symbol = "plus")
            DesignButton(stringResource(R.string.shell_free_reserve), { onEdit(Editor.Saving(null, selected, null, true)) }, Modifier.fill(), symbol = "plus")
        }
    }
    if (items.isEmpty()) {
        EmptyPlanPage(header, "banknote", stringResource(R.string.shell_no_goals_yet), stringResource(R.string.shell_goals_empty_text), addButtons)
        return
    }
    val currency = LocalCurrency.current
    // Ohne gewählten Bereich dürfen verschiedene Währungen nicht in eine Summe.
    val counted = items.filter { AreaScope.contains(snapshot.household(it.householdId), selected, currency) }
    val openRow = remember { mutableStateOf<String?>(null) }
    val goalsTitle = stringResource(R.string.shell_goals)
    val reservesTitle = stringResource(R.string.shell_reserves)
    fun LazyListScope.cards(title: String, goals: List<Goal>) {
        if (goals.isEmpty()) return
        item(key = title) { SectionTitle(title, Modifier.designContentWidth().padding(top = 8.dp)) }
        items(goals, key = { it.id }) { goal ->
            GoalCard(
                goal, snapshot.budget(goal.budgetId), openRow, onOpen = { onOpen(goal.id) }, onDeposit = { onEdit(Editor.Contribution(goal)) },
                onEdit = { onEdit(Editor.Saving(goal, null)) }, onArchive = { archiving = goal }, onDelete = { deleting = goal },
            )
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
                    StatValue(stringResource(R.string.shell_saved), money(SavingsFigures.saved(counted)), Modifier.fill(), DesignColor.saving)
                    StatValue(stringResource(R.string.plan_saving_rate), money(SavingsFigures.monthlyRate(counted)), Modifier.fill())
                }
            }
        }
        cards(goalsTitle, items.filter { !it.isReserve })
        cards(reservesTitle, items.filter { it.isReserve })
        item(key = "add") { Column(Modifier.designContentWidth()) { addButtons() } }
    }
}

/** Ein Sparziel oder eine Rücklage: Die Karte öffnet es, der Knopf zahlt ein. */
@Composable
private fun GoalCard(
    goal: Goal, budget: Budget?, openRow: MutableState<String?>,
    onOpen: () -> Unit, onDeposit: () -> Unit, onEdit: () -> Unit, onArchive: () -> Unit, onDelete: () -> Unit,
) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val target = goal.targetAmount?.takeIf { it.signum() > 0 }
    val edit = PlanAction(stringResource(R.string.shell_edit), "pencil", run = onEdit)
    val archive = PlanAction(stringResource(R.string.shell_archive_action), "archivebox", run = onArchive)
    val delete = PlanAction(stringResource(R.string.shell_delete), "trash", destructive = true, run = onDelete)
    DesignCard(padding = 0.dp) {
        ActionRow(
            goal.id, openRow, listOf(edit, archive, delete), swipe = listOf(delete, archive),
            onClick = onOpen, clickLabel = stringResource(R.string.plan_open_goal),
        ) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                MoneyRow(
                    goal.iconName, hex(goal.colorHex), goal.name, goalSubtitle(goal), money(goal.saved),
                    note = target?.let { stringResource(R.string.shell_goal_of_target, money(it)) },
                )
                if (!goal.isReserve && target != null) ProgressBar(goal.progress, DesignColor.saving)
                AdaptiveStack(spacing = 8.dp) {
                    Column(Modifier.fill().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(goalRhythm(goal), style = DesignType.caption, color = grey)
                        if (budget != null) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                Icon(Icons2.of(budget.iconName), null, Modifier.size(14.dp), tint = grey)
                                Text(budget.name, style = DesignType.caption, color = grey)
                            }
                        }
                    }
                    CapsuleButton(stringResource(R.string.shell_deposit), onDeposit, label = stringResource(R.string.plan_deposit_into, goal.name))
                }
            }
        }
    }
}

internal fun goalSubtitle(goal: Goal): String = when {
    goal.isReserve -> Texts.s(R.string.plan_no_fixed_target)
    goal.targetDate == null -> Texts.s(R.string.plan_with_target)
    else -> Texts.s(R.string.shell_goal_by, day(goal.targetDate))
}

/** „50,00 € monatlich“, „Automatisch jährlich“ oder „Manuell einzahlen“. */
internal fun goalRhythm(goal: Goal): String = when {
    !goal.automatic || goal.contributionAmount.signum() <= 0 -> Texts.s(R.string.plan_deposit_manually)
    goal.frequency == Frequency.MONTHLY -> Texts.s(R.string.plan_monthly_amount, money(goal.contributionAmount))
    else -> Texts.s(R.string.shell_automatic_frequency, goal.frequency.title.lowercase(Texts.locale))
}

@Composable
internal fun ArchiveGoalDialog(goal: Goal, onDismiss: () -> Unit, onConfirm: () -> Unit) = ConfirmDialog(
    stringResource(R.string.shell_move_to_archive_title), stringResource(R.string.shell_archive_note, goal.name),
    stringResource(R.string.shell_archive_action), onDismiss = onDismiss, onConfirm = onConfirm,
)

@Composable
internal fun DeleteGoalDialog(goal: Goal, onDismiss: () -> Unit, onConfirm: () -> Unit) = ConfirmDialog(
    stringResource(if (goal.isReserve) R.string.shell_delete_reserve_title else R.string.shell_delete_goal_title),
    goalDeletionText(goal.name, goal.isReserve), stringResource(R.string.shell_delete), destructive = true, onDismiss = onDismiss, onConfirm = onConfirm,
)
