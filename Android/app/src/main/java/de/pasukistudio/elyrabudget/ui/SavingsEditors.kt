package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.AreaMoveError
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.SavingsPlan
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Snapshot
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// MARK: - Sparen

/** Ein Ziel braucht einen Zielbetrag, automatisches Sparen einen Sparbetrag über null. */
internal fun canSaveGoal(name: String, reserve: Boolean, target: BigDecimal?, automatic: Boolean, contribution: BigDecimal?): Boolean =
    name.isNotBlank() && (reserve || (target?.signum() ?: 0) > 0) && (!automatic || (contribution?.signum() ?: 0) > 0)

@Composable
fun GoalEditor(editor: Editor.Saving, snapshot: Snapshot, repo: Repository, onClose: () -> Unit) {
    val existing = editor.existing
    val fixed = editor.fromFixed
    val household = remember { existing?.householdId ?: fixed?.householdId ?: editor.household ?: activeHouseholds(snapshot).first().id }
    var name by remember { mutableStateOf(existing?.name ?: fixed?.title.orEmpty()) }
    val reserve = existing?.isReserve ?: editor.asReserve
    var target by remember { mutableStateOf(existing?.targetAmount?.let(::amountText) ?: fixed?.amount?.let(::amountText).orEmpty()) }
    var hasDate by remember { mutableStateOf(existing?.targetDate != null) }
    var targetDate by remember { mutableStateOf(existing?.targetDate ?: LocalDate.now()) }
    var contribution by remember { mutableStateOf(existing?.contributionAmount?.takeIf { it.signum() > 0 }?.let(::amountText) ?: fixed?.let { recommendedContribution(it) }?.let(::amountText).orEmpty()) }
    var icon by remember { mutableStateOf(existing?.iconName ?: "banknote") }
    var color by remember { mutableStateOf(existing?.colorHex ?: "#34C759") }
    var automatic by remember { mutableStateOf(existing?.automatic ?: (fixed != null)) }
    var frequency by remember { mutableStateOf(existing?.frequency ?: Frequency.MONTHLY) }
    var schedule by remember { mutableStateOf(existing?.schedule ?: Schedule.FIXED_DAY) }
    var anchor by remember { mutableStateOf(existing?.anchorDate ?: LocalDate.now()) }
    var budgetId by remember { mutableStateOf(existing?.budgetId) }
    var note by remember { mutableStateOf(existing?.note.orEmpty()) }
    var fixedCostId by remember { mutableStateOf(existing?.fixedCostId ?: fixed?.id) }
    var prefillFrom by remember { mutableStateOf<FixedCost?>(null) }
    // Ein Sparziel kann nicht auf eine Ratenzahlung zeigen.
    val availableFixed = snapshot.fixedCosts.filter { !it.isInstallment }.filter { cost ->
        cost.id == fixedCostId || (
            cost.householdId == household &&
                snapshot.goals.none { it.fixedCostId == cost.id && it.id != existing?.id && !it.isArchived }
            )
    }
    val chosenFixed = availableFixed.firstOrNull { it.id == fixedCostId }
    val goalBudgets = snapshot.budgets.filter { it.householdId == household && !it.isArchived || it.id == existing?.budgetId }
    val chosenBudget = goalBudgets.firstOrNull { it.id == budgetId }
    val targetValue = parseAmount(target)
    val contributionValue = parseAmount(contribution)
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var saving by remember { mutableStateOf(false) }
    var goalProblem by remember { mutableStateOf<String?>(null) }
    EditorPage(
        title = ScreenTexts.goalEditorTitle(reserve),
        currency = snapshot.household(household)?.currency,
        problem = goalProblem, onProblemDismissed = { goalProblem = null },
        values = EditorValues(
            name, EditorValues.amount(target), hasDate, targetDate, EditorValues.amount(contribution), frequency, schedule, anchor,
            automatic, note, budgetId, fixedCostId, icon, color,
        ),
        onClose = onClose,
        saveEnabled = canSaveGoal(name, reserve, targetValue, automatic, contributionValue),
        onSave = {
            // Ein automatischer Plan bucht beim Speichern fällige Termine; das gehört nicht auf den UI-Thread.
            if (!saving && (chosenBudget != null && chosenBudget.householdId != household || chosenFixed != null && chosenFixed.householdId != household)) {
                goalProblem = Texts.s(R.string.sheets_assignment_other_area)
            } else if (!saving) {
                saving = true
                scope.launch {
                    try {
                        withContext(Dispatchers.IO) {
                            repo.saveGoal(
                                existing, household, name, reserve, if (reserve) null else targetValue, if (hasDate && !reserve) targetDate else null,
                                contributionValue ?: BigDecimal.ZERO, icon, color, automatic, anchor, frequency, schedule,
                                fixedCostId, chosenBudget?.id, true, note, true,
                            )
                        }
                        onClose()
                    } catch (error: AreaMoveError) {
                        goalProblem = error.message
                        saving = false
                    } catch (error: CancellationException) {
                        throw error
                    } catch (_: Exception) {
                        goalProblem = Texts.s(R.string.sheets_change_save_failed)
                        saving = false
                    }
                }
            }
        },
        busy = saving,
    ) {
        if (!reserve) FormSection(stringResource(R.string.editors_target_amount)) {
            Box(Modifier.padding(horizontal = 16.dp)) { BigAmount(target, label = stringResource(R.string.editors_target_amount)) { target = it } }
        }
        FormSection(stringResource(if (reserve) R.string.editors_free_reserve else R.string.editors_savings_goal), footer = ScreenTexts.goalFootnote(reserve)) {
            FormTextField(name, { name = it }, stringResource(R.string.editors_name), autoCorrect = false, capitalization = KeyboardCapitalization.Words)
            if (!reserve) {
                FormDivider()
                SwitchFormRow(stringResource(R.string.editors_set_target_date), hasDate) { hasDate = it }
                if (hasDate) {
                    FormDivider()
                    FormRow(stringResource(R.string.editors_target_date)) { DatePill(targetDate) { targetDate = it } }
                }
            }
        }
        PreviewCard(
            icon, color, name.trim().ifEmpty { stringResource(R.string.editors_goal_name) },
            stringResource(
                if (!reserve) (if (automatic) R.string.editors_goal_auto else R.string.editors_goal_manual)
                else (if (automatic) R.string.editors_reserve_auto else R.string.editors_reserve_manual),
            ),
        ) {
            ShrinkingText(areaMoney(existing?.saved(LocalDate.now()) ?: BigDecimal.ZERO), DesignType.headline)
            if (!reserve && targetValue != null && targetValue.signum() > 0) {
                Text(stringResource(R.string.editors_of_target, areaMoney(targetValue)), style = DesignType.caption, color = grey)
            }
        }
        FormSection(stringResource(R.string.editors_area)) { AreaFormRow(emptyList(), snapshot.household(household)) }
        AppearanceSection(icon, color, { icon = it }, { color = it })
        FormSection(stringResource(R.string.editors_schedule)) {
            SwitchFormRow(stringResource(R.string.editors_save_automatically), automatic) {
                automatic = it
                if (it) anchor = SavingsPlan.startWhenSwitchedOn(existing, anchor, frequency, schedule, LocalDate.now())
            }
            if (automatic) {
                FormDivider()
                AmountFormRow(stringResource(R.string.editors_savings_amount), contribution, { contribution = it })
                FormDivider()
                MenuFormRow(stringResource(R.string.editors_frequency), Frequency.entries.map { MenuOption(it, it.title) }, frequency, { frequency = it })
                if (frequency.months != null) {
                    FormDivider()
                    MenuFormRow(stringResource(R.string.editors_booking_day), Schedule.entries.map { MenuOption(it, it.title) }, schedule, { schedule = it })
                }
                FormDivider()
                FormRow(stringResource(R.string.editors_start_date)) { DatePill(anchor) { anchor = it } }
            }
        }
        if (!reserve) FormSection(stringResource(R.string.editors_goal), footer = stringResource(R.string.editors_goal_fixed_footer)) {
            val none = stringResource(R.string.editors_no_fixed_costs)
            MenuFormRow(
                stringResource(R.string.editors_fixed_costs),
                listOf(MenuOption<String?>(null, none)) + availableFixed.map { MenuOption<String?>(it.id, it.title, "calendar.badge.clock") }, chosenFixed?.id,
                onSelect = { id ->
                    if (id != fixedCostId) {
                        fixedCostId = id
                        prefillFrom = availableFixed.firstOrNull { it.id == id }
                    }
                },
            ) {
                Text(
                    chosenFixed?.title ?: none, style = DesignType.body, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    color = if (chosenFixed == null) MaterialTheme.colorScheme.primary.readable() else grey,
                )
            }
        }
        FormSection(stringResource(R.string.editors_assignment), footer = stringResource(R.string.editors_goal_budget_footer)) {
            BudgetFormRow(goalBudgets, budgetId) { budgetId = it }
        }
        FormSection(stringResource(R.string.editors_note)) {
            FormTextField(note, { note = it }, stringResource(R.string.editors_optional), singleLine = false, label = stringResource(R.string.editors_note))
        }
        prefillFrom?.let { cost ->
            AlertDialog(
                onDismissRequest = { prefillFrom = null },
                title = { Text(stringResource(R.string.editors_prefill_title)) },
                text = { Text(stringResource(R.string.editors_prefill_message, cost.title)) },
                confirmButton = {
                    TextButton(onClick = {
                        name = cost.title; target = amountText(cost.amount); contribution = amountText(recommendedContribution(cost))
                        automatic = true; frequency = Frequency.MONTHLY; schedule = Schedule.FIXED_DAY; anchor = LocalDate.now()
                        prefillFrom = null
                    }) { Text(stringResource(R.string.editors_keep_data)) }
                },
                dismissButton = { TextButton(onClick = { prefillFrom = null }) { Text(stringResource(R.string.editors_link_only)) } },
            )
        }
    }
}

@Composable
fun ContributionEditor(editor: Editor.Contribution, snapshot: Snapshot, repo: Repository, onClose: () -> Unit) {
    var amount by remember { mutableStateOf("") }
    val withdraw = editor.withdrawal
    var date by remember { mutableStateOf(LocalDate.now()) }
    var note by remember { mutableStateOf("") }
    val goal = editor.goal
    val budgets = snapshot.budgets.filter { it.householdId == goal.householdId && !it.isArchived }
    var budgetId by remember { mutableStateOf(goal.budgetId?.takeIf { id -> budgets.any { it.id == id } }) }
    var problem by remember { mutableStateOf<String?>(null) }
    val value = parseAmount(amount)
    EditorPage(
        title = stringResource(if (withdraw) R.string.sheets_withdraw else R.string.sheets_deposit),
        currency = snapshot.household(goal.householdId)?.currency,
        problem = problem, onProblemDismissed = { problem = null },
        values = EditorValues(EditorValues.amount(amount), date, note, budgetId),
        onClose = onClose,
        saveEnabled = value != null && value.signum() > 0,
        onSave = {
            // Frisch gelesen: Seit dem Öffnen kann etwas dazugekommen sein.
            if (withdraw && !repo.withdrawalAllowed(snapshot.goal(goal.id) ?: goal, value!!)) {
                problem = Texts.s(R.string.editors_withdrawal_too_high)
            } else {
                runCatching { repo.addContribution(goal, if (withdraw) value!!.negate() else value!!, date, note, budgetId) }
                    .onSuccess { onClose() }.onFailure { problem = Texts.s(R.string.sheets_change_save_failed) }
            }
        },
    ) {
        FormCard { Box(Modifier.padding(horizontal = 16.dp)) { BigAmount(amount, autoFocus = true) { amount = it } } }
        FormSection(stringResource(if (goal.isReserve) R.string.editors_free_reserve else R.string.editors_savings_goal)) {
            Text(goal.name, Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 15.dp), style = DesignType.headline)
            FormDivider()
            FormRow(stringResource(R.string.editors_date)) { DatePill(date) { date = it } }
            FormDivider()
            FormTextField(note, { note = it }, stringResource(R.string.editors_note_optional), singleLine = false)
        }
        FormSection(null, footer = stringResource(if (withdraw) R.string.editors_withdrawal_footer else R.string.editors_deposit_footer)) {
            BudgetFormRow(budgets, budgetId, stringResource(if (withdraw) R.string.editors_credit_budget else R.string.editors_deduct_budget)) { budgetId = it }
        }
    }
}

/** Monatsbetrag, der die Fixkosten bis zum nächsten Termin ansammelt, wie in der iOS-App. */
fun recommendedContribution(cost: FixedCost, today: LocalDate = LocalDate.now()): BigDecimal {
    val due = cost.nextDueDate(today) ?: return cost.amount
    val months = java.time.temporal.ChronoUnit.MONTHS.between(
        java.time.YearMonth.from(today), java.time.YearMonth.from(due),
    ).toInt().coerceAtLeast(1)
    // Aufgerundet, sonst fehlt am Termin ein Cent; die letzte Rate bucht nur den Rest.
    return cost.amount.divide(BigDecimal(months), 2, java.math.RoundingMode.CEILING)
}
