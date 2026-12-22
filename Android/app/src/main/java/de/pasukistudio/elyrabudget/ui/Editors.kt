package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.capture.PaymentPrefill
import de.pasukistudio.elyrabudget.data.AreaCurrencyForm
import de.pasukistudio.elyrabudget.data.AreaCurrencyLocked
import de.pasukistudio.elyrabudget.data.AreaMoveError
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.BudgetChoice
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Installment
import de.pasukistudio.elyrabudget.data.InstallmentForm
import de.pasukistudio.elyrabudget.data.InstallmentSchedule
import de.pasukistudio.elyrabudget.data.InstallmentText
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.activeGoal
import de.pasukistudio.elyrabudget.data.cents
import de.pasukistudio.elyrabudget.data.currencyLock
import de.pasukistudio.elyrabudget.data.parseTypedAmount
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.notify.LocalNotificationAsk
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Was gerade bearbeitet wird. */
sealed interface Editor {
    /** Eine neue Buchung kann schon Art, Betrag, Tag und das Foto eines Belegs mitbringen (aus „Erfassen“). */
    data class Transaction(
        val existing: Tx?, val household: String?, val budgetId: String? = null,
        val type: TransactionType = TransactionType.EXPENSE, val amount: BigDecimal? = null, val day: LocalDate? = null,
        // Gleich ist nur dasselbe Foto; dass zwei Editoren mit gleichem Inhalt verschieden sind, stört nicht.
        val receipt: ByteArray? = null,
        /** Eine vorgemerkte Zahlung oder ein geteilter Beleg (`CaptureHost`). */
        val payment: PaymentPrefill? = null,
    ) : Editor
    data class BudgetItem(val existing: Budget?, val household: String?) : Editor
    data class Fixed(val existing: FixedCost?, val household: String?) : Editor
    data class Saving(val existing: Goal?, val household: String?, val fromFixed: FixedCost? = null, val asReserve: Boolean = false) : Editor
    data class Area(val existing: Household?, val month: java.time.YearMonth? = null) : Editor
    data class Contribution(val goal: Goal, val withdrawal: Boolean = false) : Editor
    data class MonthlyBudget(val household: Household, val month: java.time.YearMonth, val isPrompt: Boolean = false) : Editor
}

@Composable
fun SwitchRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
        Text(label, Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = onChange)
    }
}

internal fun activeHouseholds(snapshot: Snapshot) = snapshot.households.filter { !it.isArchived }

// MARK: - Budget

/** Symbol, Name und ein Betrag, wie sie nach dem Speichern aussehen (iOS „Vorschau“). */
@Composable
internal fun PreviewCard(icon: String, color: String, name: String, detail: String, amounts: @Composable () -> Unit) {
    FormSection(stringResource(R.string.editors_preview)) {
        AdaptiveStack(Modifier.padding(horizontal = 16.dp, vertical = 14.dp), spacing = 14.dp) {
            SquareBadge(icon, color, 48)
            Column(Modifier.fill(), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(name, style = DesignType.headline, maxLines = if (stacked) Int.MAX_VALUE else 1, overflow = TextOverflow.Ellipsis)
                Text(detail, style = DesignType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Column(horizontalAlignment = if (stacked) Alignment.Start else Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) { amounts() }
        }
    }
}

@Composable
fun BudgetEditor(editor: Editor.BudgetItem, snapshot: Snapshot, repo: Repository, onClose: () -> Unit) {
    val existing = editor.existing
    val household = remember { existing?.householdId ?: editor.household ?: activeHouseholds(snapshot).first().id }
    var name by remember { mutableStateOf(existing?.name.orEmpty()) }
    var limit by remember { mutableStateOf(existing?.limit?.takeIf { it.signum() > 0 }?.let(::amountText).orEmpty()) }
    var icon by remember { mutableStateOf(existing?.iconName ?: "cart.fill") }
    var color by remember { mutableStateOf(existing?.colorHex ?: "#FF9500") }
    var includes by remember { mutableStateOf(existing?.includesFixedCosts ?: true) }
    var problem by remember { mutableStateOf<String?>(null) }
    var restorable by remember { mutableStateOf<Budget?>(null) }
    val ask = LocalNotificationAsk.current
    val limitValue = parseAmount(limit)
    val hasLimit = limitValue != null && limitValue.signum() > 0
    // Die Ausgaben des laufenden Monats, wie sie das Budget zählt.
    val spent = remember(snapshot, existing?.id, includes) {
        existing?.copy(includesFixedCosts = includes)?.let { budgetHistory(it, snapshot.transactions, YearMonth.now(), count = 1).single().second } ?: BigDecimal.ZERO
    }
    fun create() {
        runCatching { repo.saveBudget(existing, household, name, icon, color, limitValue ?: BigDecimal.ZERO, includes) }
            .onSuccess { onClose(); ask.afterBudget(limitValue ?: BigDecimal.ZERO) }
            .onFailure { problem = Texts.s(R.string.sheets_budget_save_failed) }
    }
    EditorPage(
        title = stringResource(if (existing == null) R.string.editors_new_budget else R.string.editors_budget),
        currency = snapshot.household(household)?.currency,
        problem = problem, onProblemDismissed = { problem = null },
        values = EditorValues(name, EditorValues.amount(limit), icon, color, includes),
        onClose = onClose,
        saveEnabled = name.isNotBlank(),
        onSave = {
            val archived = if (existing == null) repo.archivedBudget(name, household) else null
            if (archived != null) restorable = archived else create()
        },
    ) {
        FormSection(stringResource(R.string.sheets_limit_per_month), footer = stringResource(R.string.editors_limit_footer)) {
            Box(Modifier.padding(horizontal = 16.dp)) {
                BigAmount(limit, autoFocus = existing == null, label = stringResource(R.string.sheets_limit_per_month)) { limit = it }
            }
        }
        FormSection(stringResource(R.string.editors_name)) {
            FormTextField(name, { name = it }, stringResource(R.string.editors_name), autoCorrect = false, capitalization = KeyboardCapitalization.Words)
        }
        val grey = MaterialTheme.colorScheme.onSurfaceVariant
        PreviewCard(icon, color, name.trim().ifEmpty { stringResource(R.string.editors_budget_name) }, stringResource(R.string.editors_expenses_preview, areaMoney(spent))) {
            Text(stringResource(R.string.editors_limit), style = DesignType.caption, color = grey)
            if (hasLimit) ShrinkingText(areaMoney(limitValue), DesignType.headline)
            else Text(stringResource(R.string.editors_no_limit), style = DesignType.headline, color = grey)
        }
        FormSection(stringResource(R.string.editors_area)) { AreaFormRow(emptyList(), snapshot.household(household)) }
        AppearanceSection(icon, color, { icon = it }, { color = it })
        FormSection(null, footer = stringResource(R.string.editors_includes_footer)) {
            SwitchFormRow(stringResource(R.string.editors_count_fixed), includes) { includes = it }
        }
    }
    restorable?.let { archived ->
        AlertDialog(
            onDismissRequest = { restorable = null },
            title = { Text(stringResource(R.string.sheets_budget_restore_title)) },
            text = { Text(stringResource(R.string.sheets_budget_restore_message, archived.name)) },
            confirmButton = {
                Column(horizontalAlignment = Alignment.End) {
                    TextButton(onClick = {
                        restorable = null
                        runCatching { repo.restoreBudget(archived.id) }
                            .onSuccess { onClose(); ask.afterBudget(archived.limit) }
                            .onFailure { problem = Texts.s(R.string.sheets_budget_restore_failed) }
                    }) { Text(stringResource(R.string.shell_restore)) }
                    TextButton(onClick = { restorable = null; create() }) { Text(stringResource(R.string.sheets_budget_create_new)) }
                    TextButton(onClick = { restorable = null }) { Text(stringResource(R.string.editors_cancel)) }
                }
            },
        )
    }
}


// MARK: - Fixkosten

@Composable
fun FixedCostEditor(editor: Editor.Fixed, snapshot: Snapshot, repo: Repository, onClose: () -> Unit) {
    val existing = editor.existing
    var household by remember { mutableStateOf(existing?.householdId ?: editor.household ?: activeHouseholds(snapshot).first().id) }
    var title by remember { mutableStateOf(existing?.title.orEmpty()) }
    // Bei einer Ratenzahlung ist das Betragsfeld oben der Gesamtbetrag, die Rate steht im Ratenplan.
    var amount by remember { mutableStateOf((existing?.installmentTotal ?: existing?.amount)?.let(::amountText).orEmpty()) }
    // Beim Anlegen gewählt, danach nicht mehr umschaltbar.
    var isPlan by remember { mutableStateOf(existing?.isInstallment ?: false) }
    var mode by remember { mutableStateOf(InstallmentForm.Mode.RATE) }
    var rateText by remember { mutableStateOf(existing?.takeIf { it.isInstallment }?.amount?.let(::amountText).orEmpty()) }
    var countText by remember { mutableStateOf("") }
    var paidText by remember { mutableStateOf(existing?.paidBeforeCount?.takeIf { it > 0 }?.toString().orEmpty()) }
    var frequency by remember { mutableStateOf(existing?.frequency ?: Frequency.MONTHLY) }
    var schedule by remember { mutableStateOf(existing?.schedule ?: Schedule.FIXED_DAY) }
    var anchor by remember { mutableStateOf(existing?.anchorDate ?: LocalDate.now()) }
    var automatic by remember { mutableStateOf(existing?.automatic ?: true) }
    var budgetId by remember { mutableStateOf(existing?.budgetId) }
    var note by remember { mutableStateOf(existing?.note.orEmpty()) }
    var reminder by remember { mutableStateOf(existing?.reminderEnabled ?: true) }
    var paused by remember { mutableStateOf(existing?.isPaused ?: false) }
    var pauseUntil by remember { mutableStateOf(existing?.pauseUntil ?: LocalDate.now()) }
    var goalEditor by remember { mutableStateOf<Editor.Saving?>(null) }
    val costScope = androidx.compose.runtime.rememberCoroutineScope()
    var savingCost by remember { mutableStateOf(false) }
    var costProblem by remember { mutableStateOf<String?>(null) }
    val ask = LocalNotificationAsk.current
    val areas = activeHouseholds(snapshot)
    val areaCurrency = snapshot.household(household)?.currency
    // Bei einer Ratenzahlung auch mit Tausendertrennzeichen („1.234,56“).
    val value = if (isPlan) parseTypedAmount(amount) else parseAmount(amount)
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val today = LocalDate.now()
    val form = InstallmentForm(
        total = value?.let { if (isPlan) it.cents() else it }, mode = mode, rateInput = parseTypedAmount(rateText), countInput = countText.toIntOrNull(),
        unreadable = amount.isNotBlank() && value == null ||
            mode == InstallmentForm.Mode.RATE && rateText.isNotBlank() && parseTypedAmount(rateText) == null,
        paidBeforeCount = paidText.toIntOrNull() ?: 0,
        storedPaidBefore = existing?.takeIf { it.isInstallment }?.let { it.paidBeforeCount to it.paidBeforeAmount },
    )
    // Frühere Raten gelten als bezahlt und werden nicht nachgebucht.
    val start = if (isPlan && existing == null) maxOf(anchor, today) else anchor
    val installment = if (isPlan && form.isComplete) Installment(value!!, form.paidBeforeAmount, form.paidBeforeCount) else null
    // Der Plan, wie er nach dem Speichern stünde, bevor etwas gebucht ist.
    val enteredPlan = installment?.let {
        val rate = form.rate!!
        val cost = FixedCost(
            id = existing?.id ?: "vorschau", householdId = household, budgetId = budgetId, title = title, amount = rate,
            frequency = Frequency.MONTHLY, schedule = schedule, anchorDate = start,
            effectiveDate = repo.effectiveDate(
                existing, household, budgetId, rate, Frequency.MONTHLY, schedule, start, automatic, reminder, paused,
                pauseUntil.takeIf { paused }, it,
            ),
            dayOfMonth = start.dayOfMonth, automatic = automatic, isPaused = paused, pauseUntil = pauseUntil.takeIf { paused },
            note = note, skipped = existing?.skipped.orEmpty(), installmentTotal = it.total,
            paidBeforeAmount = it.paidBeforeAmount, paidBeforeCount = it.paidBeforeCount,
        )
        InstallmentSchedule.of(cost, snapshot.transactions)
    }
    EditorPage(
        title = existing?.title ?: stringResource(if (isPlan) R.string.editors_installment_plan else R.string.editors_fixed_costs),
        currency = areaCurrency,
        problem = costProblem, onProblemDismissed = { costProblem = null },
        values = EditorValues(
            title, EditorValues.amount(amount, value), isPlan, frequency, schedule, anchor, automatic, reminder, paused, pauseUntil, note,
            budgetId, household, mode, EditorValues.amount(rateText, parseTypedAmount(rateText)), countText, paidText.toIntOrNull() ?: 0,
        ),
        onClose = onClose,
        // Null ist hier erlaubt, ein leeres Feld nicht.
        saveEnabled = title.isNotBlank() && value != null && (!isPlan || form.isComplete),
        onSave = {
            // Ein automatischer Eintrag bucht beim Speichern fällige Termine; das gehört nicht auf den UI-Thread.
            if (!savingCost && budgetId != null && snapshot.budget(budgetId)?.householdId != household) {
                costProblem = Texts.s(R.string.sheets_fixed_budget_other_area)
            } else if (!savingCost) {
                savingCost = true
                costScope.launch {
                    try {
                        withContext(Dispatchers.IO) {
                            repo.saveFixedCost(
                                existing, household, budgetId, title, if (isPlan) form.rate!! else value!!,
                                if (isPlan) Frequency.MONTHLY else frequency, schedule, start, automatic, note, reminder, paused, pauseUntil,
                                bookDue = true, installment = installment,
                            )
                        }
                        onClose()
                        if (!automatic && reminder) ask.afterReminder()
                    } catch (error: AreaMoveError) {
                        costProblem = error.message
                        savingCost = false
                    } catch (error: CancellationException) {
                        throw error
                    } catch (_: Exception) {
                        costProblem = Texts.s(R.string.sheets_change_save_failed)
                        savingCost = false
                    }
                }
            }
        },
        busy = savingCost,
    ) {
        FormSection(null, footer = missingInput(amount = value == null, title = title.isBlank(), label = true)) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (isPlan) Text(stringResource(R.string.editors_total_amount), style = DesignType.footnote, color = grey)
                BigAmount(amount, autoFocus = existing == null, keepSeparators = isPlan) { amount = it }
                // Beim Anlegen gewählt, danach nicht mehr zu ändern.
                Segmented(
                    listOf(false to stringResource(R.string.editors_fixed_costs), true to stringResource(R.string.editors_installment_plan)), isPlan,
                    { plan ->
                        // Ohne Raten versteht das Feld kein Tausendertrennzeichen.
                        if (!plan) parseTypedAmount(amount)?.let { amount = amountText(it) }
                        isPlan = plan
                    },
                    enabled = existing == null,
                )
            }
        }
        FormSection(null) {
            FormTextField(title, { title = it }, stringResource(R.string.editors_label), autoCorrect = false)
            FormDivider()
            // Ratenzahlungen sind monatlich.
            if (!isPlan) {
                MenuFormRow(stringResource(R.string.editors_frequency), Frequency.entries.map { MenuOption(it, it.title) }, frequency, { frequency = it })
                FormDivider()
            }
            if (isPlan || frequency.months != null) {
                MenuFormRow(stringResource(R.string.editors_booking_day), Schedule.entries.map { MenuOption(it, it.title) }, schedule, { schedule = it })
                FormDivider()
            }
            if (isPlan && existing == null) FormRow(stringResource(R.string.editors_next_installment_on)) { DatePill(start, earliest = today) { anchor = it } }
            else FormRow(stringResource(R.string.editors_start_date)) { DatePill(anchor) { anchor = it } }
        }
        FormSection(
            stringResource(R.string.editors_area),
            footer = if (existing != null && areas.size > 1) stringResource(R.string.editors_area_on_create) else null,
        ) {
            BudgetFormRow(snapshot.budgets.filter { it.householdId == household && !it.isArchived || it.id == existing?.budgetId }, budgetId) { budgetId = it }
            FormDivider()
            AreaFormRow(areas, snapshot.household(household), locked = existing != null) { area ->
                // Budgets gehören zu einem Bereich; das gleichnamige im neuen geht mit.
                budgetId = BudgetChoice(household, budgetId).moved(area, snapshot.budgets).budgetId
                household = area
            }
        }
        if (isPlan) {
            InstallmentSection(
                form = form, rateText = rateText, countText = countText, paidText = paidText, offersCount = existing == null,
                preview = enteredPlan?.let { InstallmentText.preview(it, { v -> Currencies.format(v, areaCurrency) }, ::day) },
                notice = enteredPlan?.let { InstallmentText.dueNotice(it, automatic, existing == null, { v -> Currencies.format(v, areaCurrency) }) },
                state = enteredPlan.takeIf { existing != null },
                onMode = { mode = it }, onRate = { rateText = it }, onCount = { countText = it }, onPaid = { paidText = it },
            )
        }
        FormSection(null) {
            SwitchFormRow(stringResource(R.string.editors_book_automatically), automatic) { automatic = it }
            FormDivider()
            if (!automatic) {
                SwitchFormRow(stringResource(R.string.editors_remind), reminder) { reminder = it }
                FormNote(stringResource(R.string.editors_remind_footer))
                FormDivider()
            }
            FormTextField(note, { note = it }, stringResource(R.string.editors_note_optional), singleLine = false)
        }
        if (existing != null && !isPlan) {
            val linked = snapshot.activeGoal(existing)
            FormSection(stringResource(R.string.editors_savings), footer = if (linked == null) stringResource(R.string.editors_savings_footer) else null) {
                ActionLine(
                    stringResource(if (linked != null) R.string.editors_edit_goal else R.string.editors_create_goal), "banknote",
                    MaterialTheme.colorScheme.primary.readable(),
                ) { goalEditor = Editor.Saving(linked, existing.householdId, fromFixed = if (linked == null) existing else null) }
            }
        }
        FormSection(null) {
            SwitchFormRow(stringResource(if (isPlan) R.string.editors_pause_plan else R.string.editors_pause_fixed), paused) { paused = it }
            if (paused) {
                FormDivider()
                FormRow(stringResource(R.string.editors_paused_until)) { DatePill(pauseUntil) { pauseUntil = it } }
                FormNote(stringResource(if (isPlan) R.string.editors_pause_plan_footer else R.string.editors_pause_fixed_footer))
            }
        }
    }
    // Ein eigenes Blatt darüber: Es schließt nur sich selbst.
    goalEditor?.let { goal ->
        CompositionLocalProvider(LocalCaptureBack provides null) { GoalEditor(goal, snapshot, repo) { goalEditor = null } }
    }
}

/** Symbol und Farbe wie im iOS-Abschnitt „Darstellung“. */
@Composable
internal fun AppearanceSection(icon: String, color: String, onIcon: (String) -> Unit, onColor: (String) -> Unit) {
    var allIcons by remember { mutableStateOf(false) }
    val accent = hex(color)
    FormSection(stringResource(R.string.editors_appearance)) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.editors_icon), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (allIcons) IconPickerSheet(icon, color, onIcon) { allIcons = false }
            androidx.compose.foundation.layout.FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp), maxItemsInEachRow = 5, modifier = Modifier.fillMaxWidth()) {
                for (name in Icons2.budgetFeatured) {
                    val on = name == icon
                    Box(
                        Modifier.size(52.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                            .background(if (on) accent.copy(alpha = 0.18f) else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f))
                            .let { if (on) it.border(2.dp, accent, androidx.compose.foundation.shape.RoundedCornerShape(12.dp)) else it }
                            .clickable { onIcon(name) },
                        contentAlignment = Alignment.Center,
                    ) { Icon(Icons2.of(name), null, tint = if (on) accent else MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(22.dp)) }
                }
            }
            Row(Modifier.fillMaxWidth().clickable { allIcons = true }.padding(top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.editors_more_icons), Modifier.weight(1f))
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f))
            }
        }
        FormDivider()
        Column(Modifier.padding(horizontal = 16.dp, vertical = 14.dp)) { EditorColorPicker(color, onColor) }
    }
}

// MARK: - Bereich

@Composable
fun AreaEditor(editor: Editor.Area, snapshot: Snapshot, vm: de.pasukistudio.elyrabudget.AppViewModel, onClose: () -> Unit) {
    val repo = vm.repo
    var sharing by remember { mutableStateOf(false) }
    val existing = editor.existing
    val month = editor.month ?: java.time.YearMonth.now()
    var name by remember { mutableStateOf(existing?.name.orEmpty()) }
    // Nur für einen neuen Bereich; einen bestehenden ändert das Blatt „Monatsbudget“.
    var budget by remember { mutableStateOf("") }
    var showsMonthlyBudget by remember { mutableStateOf(false) }
    var icon by remember { mutableStateOf(existing?.iconName ?: "person.2.fill") }
    var color by remember { mutableStateOf(existing?.colorHex ?: Repository.BRAND_HEX) }
    var green by remember { mutableStateOf(existing?.greenThreshold ?: 70) }
    var orange by remember { mutableStateOf(existing?.orangeThreshold ?: 100) }
    var roundUp by remember { mutableStateOf(existing?.roundUpEnabled ?: false) }
    var confirmRoundUp by remember { mutableStateOf(false) }
    val keepsName = Household.keepsName(existing, snapshot.households)
    val nameTaken = Household.isNameTaken(name, existing, snapshot.households)
    // Die Währung: ein neuer Bereich beginnt mit der Standardwährung der Person; mit Inhalt oder als Mitglied steht sie fest.
    val own = vm.settings.values.collectAsState().value.currency
    val session by vm.session.collectAsState()
    var accountStatus by remember { mutableStateOf<AccountAreaStatus>(AccountAreaStatus.Checking) }
    androidx.compose.runtime.LaunchedEffect(existing?.id, session) {
        accountStatus = existing?.let { vm.areas.status(it.id) } ?: AccountAreaStatus.Unknown
    }
    var currencyCode by remember { mutableStateOf(existing?.currency ?: "") }
    var problem by remember { mutableStateOf<String?>(null) }
    val chosenCurrency = AreaCurrencyForm.chosen(currencyCode, own)
    val currencyLock = remember(snapshot, existing?.id, accountStatus) { existing?.let { repo.currencyLock(it, accountStatus) } }
    EditorPage(
        title = existing?.name ?: stringResource(R.string.editors_new_area),
        currency = chosenCurrency,
        problem = problem, onProblemDismissed = { problem = null },
        values = EditorValues(
            name, icon, color, EditorValues.amount(budget), green, orange, roundUp,
            // Die vorgeschlagene Standardwährung zu bestätigen ist keine Änderung.
            currencyCode.takeIf { it != (existing?.currency ?: own) },
        ),
        onClose = onClose,
        saveEnabled = name.isNotBlank() && !nameTaken,
        onSave = {
            try {
                // Das Monatsbudget kann sich im eigenen Blatt darüber gerade geändert haben.
                val stored = existing?.let { snapshot.household(it.id) ?: it }
                val id = repo.saveHousehold(
                    stored, name, icon, color, stored?.standardMonthlyBudget ?: parseAmount(budget) ?: BigDecimal.ZERO,
                    currency = AreaCurrencyForm.saved(existing, currencyCode, own, currencyLock),
                )
                repo.saveAreaOptions(id, green, orange.coerceAtLeast(green + 1), roundUp)
                if (existing == null) vm.selectedHousehold.value = id
                onClose()
            } catch (error: AreaCurrencyLocked) {
                problem = error.message
            } catch (_: Exception) {
                problem = Texts.s(R.string.sheets_area_save_failed)
            }
        },
    ) {
        val grey = MaterialTheme.colorScheme.onSurfaceVariant
        FormSection(stringResource(R.string.editors_area), footer = if (keepsName) stringResource(R.string.editors_keeps_name) else if (nameTaken) stringResource(R.string.editors_name_taken) else null) {
            if (keepsName) Text(name, Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 15.dp), style = DesignType.body, color = grey)
            else FormTextField(name, { name = it }, stringResource(R.string.editors_name), autoCorrect = false)
        }
        if (existing != null) {
            // „Persönlich“ bleibt privat, außer es ist schon im Konto geteilt: Dann führt der Weg zu den Mitgliedern.
            val shared = accountStatus == AccountAreaStatus.Member || (accountStatus as? AccountAreaStatus.Owner)?.let { it.others > 0 } == true
            if (existing.isPersonal(snapshot.households) && !shared) {
                FormSection(stringResource(R.string.editors_sharing), footer = stringResource(R.string.sheets_area_private_footer)) {
                    ActionLine(stringResource(R.string.sheets_area_private), "lock", grey)
                }
            } else FormSection(stringResource(R.string.editors_sharing)) {
                ActionLine(stringResource(R.string.editors_share_members), "person.2.badge.plus", MaterialTheme.colorScheme.primary.readable()) { sharing = true }
                AreaSharingNotice(vm, existing.id, Modifier.padding(horizontal = 17.dp).padding(bottom = 14.dp))
            }
        }
        FormSection(
            stringResource(R.string.currencyui_currency),
            footer = currencyLock?.text ?: stringResource(R.string.currencyui_currency_footer),
        ) {
            val known = AreaCurrencyForm.isKnown(chosenCurrency)
            val options = AreaCurrencyForm.choices(chosenCurrency, own)
            if (currencyLock != null || !known) FormRow(stringResource(R.string.currencyui_currency)) {
                Text(Currencies.title(chosenCurrency), style = DesignType.body, color = grey)
            } else MenuFormRow(stringResource(R.string.currencyui_currency), options.map { MenuOption(it, Currencies.title(it)) }, chosenCurrency, { currencyCode = it })
        }
        if (existing != null) FormSection(null) {
            val amount = snapshot.monthlyBudget(snapshot.household(existing.id) ?: existing, month)
            FormRow(stringResource(R.string.sheets_monthly_budget), onClick = { showsMonthlyBudget = true }) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(if (amount.signum() > 0) areaMoney(amount) else stringResource(R.string.editors_no_limit), style = DesignType.body, color = grey)
                    Chevron()
                }
            }
        } else FormSection(stringResource(R.string.sheets_monthly_budget), footer = stringResource(R.string.sheets_monthly_each_footer_new)) {
            AmountFormRow(stringResource(R.string.sheets_monthly_each), budget, { budget = it }, stringResource(R.string.editors_no_limit))
        }
        FormSection(stringResource(R.string.editors_budget_status), footer = ScreenTexts.budgetStatusFootnote(green, orange)) {
            StepperRow(stringResource(R.string.editors_green_up_to), stringResource(R.string.editors_percent, green), Ios.green(), { green = (green - 1).coerceAtLeast(1) }, { green = (green + 1).coerceAtMost(orange - 1) })
            FormDivider()
            StepperRow(stringResource(R.string.editors_orange_up_to), stringResource(R.string.editors_percent, orange), Ios.orange(), { orange = (orange - 1).coerceAtLeast(green + 1) }, { orange += 1 })
            FormDivider()
            FormRow(stringResource(R.string.editors_red_from)) { Text(stringResource(R.string.editors_percent, orange + 1), color = Ios.red()) }
        }
        FormSection(stringResource(R.string.editors_automatic_saving)) {
            SwitchFormRow(stringResource(R.string.editors_round_up), roundUp) { if (it) confirmRoundUp = true else roundUp = false }
            FormNote(ScreenTexts.ROUND_UP_FOOTNOTE)
        }
        // Wie iOS: dieselbe Auswahl wie bei Budgets, erst die häufigen Symbole, dann „Weitere Icons“.
        AppearanceSection(icon, color, { icon = it }, { color = it })
        if (existing != null) {
            val isLast = !existing.isArchived && snapshot.households.count { !it.isArchived } <= 1
            val permanent = vm.areas.isPermanent(existing.id)
            if (permanent) FormFooter(stringResource(R.string.sharing_removal_personal))
            else FormSection(null, footer = if (isLast) stringResource(R.string.editors_last_area) else null) {
                Column {
                    if (!existing.isArchived) {
                        RemovalRow(Icons.Filled.Archive, stringResource(R.string.editors_archive), enabled = !isLast) {
                            repo.archiveHousehold(existing.id, true)
                            if (vm.selectedHousehold.value == existing.id) vm.selectedHousehold.value = null
                            onClose()
                        }
                        FormDivider()
                    }
                    AreaRemovalSection(vm, existing, isLast = isLast, onRemoved = {
                        if (vm.selectedHousehold.value == existing.id) vm.selectedHousehold.value = null
                        onClose()
                    })
                }
            }
        }
    }
    if (sharing && existing != null) {
        SharingSheet(vm, existing, onClose = { sharing = false }, onLeft = { vm.selectedHousehold.value = null; onClose() })
    }
    if (showsMonthlyBudget && existing != null) {
        // Ein eigenes Blatt darüber: Es schließt nur sich selbst.
        CompositionLocalProvider(LocalCaptureBack provides null) {
            MonthlyBudgetEditor(Editor.MonthlyBudget(existing, month), snapshot, vm.repo) { showsMonthlyBudget = false }
        }
    }
    if (confirmRoundUp) {
        AlertDialog(
            onDismissRequest = { confirmRoundUp = false },
            title = { Text(stringResource(R.string.editors_round_up_title)) },
            text = { Text(stringResource(R.string.sheets_round_up_message)) },
            confirmButton = { TextButton(onClick = { confirmRoundUp = false; roundUp = true }) { Text(stringResource(R.string.editors_round_up_enable)) } },
            dismissButton = { TextButton(onClick = { confirmRoundUp = false }) { Text(stringResource(R.string.editors_cancel)) } },
        )
    }
}

@Composable
private fun StepperRow(label: String, value: String, tint: androidx.compose.ui.graphics.Color, onMinus: () -> Unit, onPlus: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Text(value, color = tint, modifier = Modifier.padding(end = 14.dp))
        Row(Modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(9.dp)).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f))) {
            Text("−", Modifier.clickable(onClick = onMinus).padding(horizontal = 16.dp, vertical = 6.dp), style = MaterialTheme.typography.titleMedium)
            Box(Modifier.width(1.dp).height(20.dp).align(Alignment.CenterVertically).background(MaterialTheme.colorScheme.outline))
            Text("+", Modifier.clickable(onClick = onPlus).padding(horizontal = 16.dp, vertical = 6.dp), style = MaterialTheme.typography.titleMedium)
        }
    }
}
