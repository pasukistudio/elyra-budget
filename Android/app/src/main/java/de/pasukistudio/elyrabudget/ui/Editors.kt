package de.pasukistudio.elyrabudget.ui

import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import de.pasukistudio.elyrabudget.data.AmountInputText
import de.pasukistudio.elyrabudget.data.AreaCurrencyForm
import de.pasukistudio.elyrabudget.data.AreaCurrencyLocked
import de.pasukistudio.elyrabudget.data.AreaMoveChoices
import de.pasukistudio.elyrabudget.data.currencyLock
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus
import de.pasukistudio.elyrabudget.data.AreaMoveError
import de.pasukistudio.elyrabudget.data.Currencies
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Group
import androidx.compose.material.icons.filled.EventRepeat
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.graphics.asImageBitmap
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.parseTypedAmount
import de.pasukistudio.elyrabudget.data.cents
import de.pasukistudio.elyrabudget.data.InstallmentText
import de.pasukistudio.elyrabudget.data.InstallmentSchedule
import de.pasukistudio.elyrabudget.data.InstallmentForm
import de.pasukistudio.elyrabudget.data.Installment
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.TransactionType
import java.math.BigDecimal
import java.time.LocalDate

/** Was gerade bearbeitet wird. */
sealed interface Editor {
    /** Eine neue Buchung kann schon Art, Betrag, Tag und das Foto eines Belegs mitbringen (aus „Erfassen“). */
    data class Transaction(
        val existing: Tx?, val household: String?, val budgetId: String? = null,
        val type: TransactionType = TransactionType.EXPENSE, val amount: BigDecimal? = null, val day: LocalDate? = null,
        // Gleich ist nur dasselbe Foto; dass zwei Editoren mit gleichem Inhalt verschieden sind, stört nicht.
        val receipt: ByteArray? = null,
        /** Eine vorgemerkte Zahlung oder ein geteilter Beleg (`CaptureHost`). */
        val payment: de.pasukistudio.elyrabudget.capture.PaymentPrefill? = null,
    ) : Editor
    data class BudgetItem(val existing: Budget?, val household: String?) : Editor
    data class Fixed(val existing: FixedCost?, val household: String?) : Editor
    data class Saving(val existing: Goal?, val household: String?, val fromFixed: FixedCost? = null, val asReserve: Boolean = false) : Editor
    data class Area(val existing: Household?, val month: java.time.YearMonth? = null) : Editor
    data class Contribution(val goal: Goal, val withdrawal: Boolean = false) : Editor
    data class MonthlyBudget(val household: Household, val month: java.time.YearMonth) : Editor
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun <T> Dropdown(label: String, options: List<Pair<T, String>>, selected: T?, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    ExposedDropdownMenuBox(expanded = open, onExpandedChange = { open = it }) {
        OutlinedTextField(
            value = options.firstOrNull { it.first == selected }?.second.orEmpty(),
            onValueChange = {},
            readOnly = true,
            label = { Text(label) },
            trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(open) },
            modifier = Modifier.fillMaxWidth().menuAnchor(),
        )
        ExposedDropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for ((value, text) in options) {
                DropdownMenuItem(text = { Text(text) }, onClick = { onSelect(value); open = false })
            }
        }
    }
}

@Composable
fun SwitchRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
        Text(label, Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = onChange)
    }
}

private fun activeHouseholds(snapshot: Snapshot) = snapshot.households.filter { !it.isArchived }

@Composable
private fun HouseholdChoice(snapshot: Snapshot, selected: String, locked: Boolean, onSelect: (String) -> Unit) {
    val options = activeHouseholds(snapshot).map { it.id to it.name }
    if (options.size > 1 && !locked) Dropdown(stringResource(R.string.editors_area), options, selected, onSelect)
}

// MARK: - Buchung

@Composable
fun TransactionEditor(editor: Editor.Transaction, snapshot: Snapshot, vm: de.pasukistudio.elyrabudget.AppViewModel, onClose: () -> Unit) {
    val repo = vm.repo
    val existing = editor.existing
    val transactionId = remember { existing?.id ?: java.util.UUID.randomUUID().toString().lowercase() }
    var receiptPath by remember { mutableStateOf(existing?.receiptPath) }
    // Belege, die in diesem Editor neu entstanden sind; was nicht gespeichert wird, fliegt beim Schließen raus.
    val addedReceipts = remember { mutableListOf<String>() }
    var savedReceipt by remember { mutableStateOf<String?>(null) }
    androidx.compose.runtime.DisposableEffect(Unit) {
        onDispose { addedReceipts.filter { it != savedReceipt }.forEach(vm::discardReceipt) }
    }
    var household by remember { mutableStateOf(existing?.householdId ?: editor.household ?: activeHouseholds(snapshot).first().id) }
    var title by remember { mutableStateOf(existing?.title ?: editor.payment?.title.orEmpty()) }
    var amount by remember { mutableStateOf((existing?.amount ?: editor.amount)?.let(::amountText).orEmpty()) }
    var type by remember { mutableStateOf(existing?.type ?: editor.type) }
    var date by remember { mutableStateOf(existing?.date ?: editor.day ?: LocalDate.now()) }
    var budgetId by remember { mutableStateOf(existing?.budgetId ?: editor.budgetId) }
    var note by remember { mutableStateOf(existing?.note ?: editor.payment?.note.orEmpty()) }
    val value = parseAmount(amount)
    var confirmingMove by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    val moved = existing != null && existing.householdId != household
    // Eine bestehende Buchung geht nicht in einen Bereich mit anderer Währung.
    val areas = activeHouseholds(snapshot)
    val blockedAreas = if (existing != null) AreaMoveChoices.blocked(areas, existing.householdId) else emptySet()
    // Das mitgebrachte Foto wird wie ein hier gewähltes angehängt; so lange wartet das Speichern.
    var attaching by remember { mutableStateOf(editor.receipt != null) }
    // Ein geteilter Beleg braucht Pro; ohne wartet er, falls die Person es aus diesem Editor kauft.
    val pro by vm.isPro.collectAsState()
    var attached by remember { mutableStateOf(false) }
    androidx.compose.runtime.LaunchedEffect(pro) {
        val shared = editor.payment?.receipt?.takeIf { pro }
        if (attached || (editor.receipt == null && shared == null)) return@LaunchedEffect
        attached = true
        attaching = true
        val area = household
        val path = withContext(Dispatchers.IO) {
            (editor.receipt ?: runCatching { shared?.readBytes() }.getOrNull())?.let { vm.addReceipt(area, transactionId, it) }
        }
        if (path == null) problem = de.pasukistudio.elyrabudget.Texts.s(R.string.editors_receipt_too_large)
        else { addedReceipts += path; receiptPath = path }
        attaching = false
    }
    // Eine Zahlung ginge beim Schließen verloren: Dort fragt der Editor auch ohne Änderung nach.
    var held by remember { mutableStateOf(false) }
    val areaCurrency = snapshot.household(household)?.currency
    androidx.compose.runtime.LaunchedEffect(areaCurrency) {
        val payment = editor.payment ?: return@LaunchedEffect
        held = true
        if (areaCurrency != null) amount = amountAfterAreaChange(amount, payment, areaCurrency)
    }
    fun save() {
        try {
            repo.saveTransaction(existing, household, budgetId, title, value!!, date, note, type, receiptPath, transactionId)
        } catch (error: AreaMoveError) {
            problem = error.message
            return
        }
        savedReceipt = receiptPath
        vm.keepReceipt(receiptPath)
        // Ersetzt oder entfernt: Die alte Datei braucht niemand mehr.
        existing?.receiptPath?.takeIf { it != receiptPath }?.let(vm::releaseReceipt)
        onClose()
    }
    if (confirmingMove) {
        AlertDialog(
            onDismissRequest = { confirmingMove = false },
            title = { Text(stringResource(R.string.editors_move_title)) },
            text = {
                Text(
                    stringResource(R.string.editors_move_message, snapshot.householdName(household), snapshot.householdName(existing?.householdId.orEmpty())),
                )
            },
            confirmButton = { TextButton(onClick = { confirmingMove = false; save() }) { Text(stringResource(R.string.editors_move)) } },
            dismissButton = { TextButton(onClick = { confirmingMove = false }) { Text(stringResource(R.string.editors_cancel)) } },
        )
    }
    val missingAmount = value == null || value.signum() <= 0
    val missingTitle = title.isBlank()
    val missing = if (missingAmount && missingTitle) R.string.editors_missing_both else if (missingAmount) R.string.editors_missing_amount
    else if (missingTitle) R.string.editors_missing_title else null
    val budgets = snapshot.budgets.filter { it.householdId == household && !it.isArchived }
    val chosen = budgets.firstOrNull { it.id == budgetId }
    EditorPage(
        title = stringResource(if (existing == null) R.string.editors_new_transaction else R.string.editors_transaction),
        currency = snapshot.household(household)?.currency,
        problem = problem, onProblemDismissed = { problem = null },
        values = EditorValues(title, EditorValues.amount(amount), date, note, type, budgetId, household, receiptPath, held),
        onClose = onClose,
        saveEnabled = title.isNotBlank() && value != null && value.signum() > 0 && !attaching,
        onSave = { if (moved) confirmingMove = true else save() },
        onDelete = existing?.let { { vm.deleteTransaction(it.id); onClose() } },
        deleteTitle = stringResource(R.string.editors_delete_transaction),
        deleteText = existing?.let { tx ->
            transactionDeletionText(tx.title, tx.hasReceipt, tx.hasLinkedContribution) + (
                if (tx.fixedCostId != null) " " + fixedCostBookingDeletionText(tx.fixedCostAutomatic == true || snapshot.fixedCost(tx.fixedCostId)?.automatic == true) else ""
                )
        } ?: stringResource(R.string.editors_delete_transaction_fallback),
    ) {
        FormCard(Modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(27.dp))) {
            Box(Modifier.padding(horizontal = 16.dp).padding(top = 16.dp, bottom = 15.dp)) {
                Segmented(TransactionType.entries.map { it to it.title }, type, { type = it })
            }
            FormDivider()
            BigAmount(amount, autoFocus = existing == null && editor.amount == null && editor.payment == null) { amount = it }
        }
        if (missing != null) {
            Text(
                stringResource(missing),
                Modifier.fillMaxWidth().offset(y = (-16).dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        editor.payment?.let { payment ->
            PaymentSection(payment, snapshot, vm, household, value, date, attached = receiptPath != null, onDone = onClose) { problem = it }
        }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            FormHeader(stringResource(R.string.editors_details))
            FormCard {
                // Der Betrag steht schon da: Es fehlt nur die Beschreibung.
                FormTextField(title, { title = it }, stringResource(R.string.editors_description), autoFocus = existing == null && editor.amount != null && editor.payment == null)
                FormDivider()
                FormRow(stringResource(R.string.editors_budget)) {
                    MenuValue(
                        listOf<Triple<String?, String, @Composable (() -> Unit)?>>(Triple(null, stringResource(R.string.editors_no_budget), null)) +
                            budgets.map { b -> Triple<String?, String, @Composable (() -> Unit)?>(b.id, b.name) { Icon(Icons2.of(b.iconName), null, tint = hex(b.colorHex), modifier = Modifier.size(20.dp)) } },
                        budgetId,
                        valueContent = {
                            if (chosen != null) {
                                Icon(Icons2.of(chosen.iconName), null, tint = hex(chosen.colorHex), modifier = Modifier.size(18.dp))
                                Text(chosen.name, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                            } else Text(stringResource(R.string.editors_no_budget), color = MaterialTheme.colorScheme.primary, maxLines = 1)
                        },
                        onSelect = { budgetId = it },
                    )
                }
                FormDivider()
                FormRow(stringResource(R.string.editors_date)) { DatePill(date) { date = it } }
            }
            FormFooter(
                when (type) {
                    TransactionType.EXPENSE -> stringResource(R.string.editors_footer_expense)
                    TransactionType.REFUND -> stringResource(R.string.editors_footer_refund)
                    TransactionType.INCOME -> stringResource(R.string.editors_footer_income)
                },
            )
        }
        AreaRow(areas, household, locked = existing?.fixedCostId != null || existing?.savingsGoalId != null, blocked = blockedAreas) { area ->
            if (area != household) {
                // Budgets gehören zu einem Bereich; das gleichnamige im neuen Bereich übernehmen.
                val name = snapshot.budget(budgetId)?.name
                budgetId = snapshot.budgets.firstOrNull {
                    it.householdId == area && !it.isArchived && name != null && it.name.equals(name, ignoreCase = true)
                }?.id
                // Der Beleg einer neuen Buchung liegt im Ordner ihres Bereichs und zieht mit um.
                if (existing == null) receiptPath = receiptPath?.let { path ->
                    vm.receipts.read(path)?.let { vm.addReceipt(area, transactionId, it) }?.also { addedReceipts += it }
                }
                household = area
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            FormHeader(stringResource(R.string.editors_note))
            FormCard { FormTextField(note, { note = it }, stringResource(R.string.editors_optional), singleLine = false, minHeight = 125) }
        }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            FormHeader(stringResource(R.string.editors_receipt))
            ReceiptSection(vm, household, transactionId, receiptPath) {
                receiptPath = it
                if (it != null && it != existing?.receiptPath) addedReceipts += it
            }
        }
    }
}

// MARK: - Budget

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun BudgetEditor(editor: Editor.BudgetItem, snapshot: Snapshot, repo: Repository, onClose: () -> Unit) {
    val existing = editor.existing
    var household by remember { mutableStateOf(existing?.householdId ?: editor.household ?: activeHouseholds(snapshot).first().id) }
    var name by remember { mutableStateOf(existing?.name.orEmpty()) }
    var limit by remember { mutableStateOf(existing?.limit?.takeIf { it.signum() > 0 }?.let(::amountText).orEmpty()) }
    var icon by remember { mutableStateOf(existing?.iconName ?: "cart.fill") }
    var color by remember { mutableStateOf(existing?.colorHex ?: "#FF9500") }
    var includes by remember { mutableStateOf(existing?.includesFixedCosts ?: true) }
    var allIcons by remember { mutableStateOf(false) }
    val limitValue = parseAmount(limit)
    EditorPage(
        title = stringResource(if (existing == null) R.string.editors_new_budget else R.string.editors_budget),
        currency = snapshot.household(household)?.currency,
        values = EditorValues(name, EditorValues.amount(limit), icon, color, includes, household),
        onClose = onClose,
        saveEnabled = name.isNotBlank(),
        onSave = {
            repo.saveBudget(existing, household, name, icon, color, parseAmount(limit) ?: BigDecimal.ZERO, includes)
            onClose()
        },
        onDelete = existing?.let { { repo.deleteBudget(it.id); onClose() } },
        deleteTitle = stringResource(R.string.editors_delete_budget),
        deleteText = existing?.let { budgetDeletionText(snapshot, it) }.orEmpty(),
    ) {
        val accent = hex(color)
        FormSection(stringResource(R.string.editors_preview)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                SquareBadge(icon, color, 48)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(name.trim().ifEmpty { stringResource(R.string.editors_budget_name) }, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                    Text(stringResource(R.string.editors_expenses_preview, areaMoney(BigDecimal.ZERO)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(stringResource(R.string.editors_limit), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    if (limitValue != null && limitValue.signum() > 0) Text(areaMoney(limitValue), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    else Text(stringResource(R.string.editors_no_limit), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        FormSection(stringResource(R.string.editors_budget), footer = stringResource(R.string.editors_limit_footer)) {
            FormTextField(name, { name = it }, stringResource(R.string.editors_name), autoCorrect = false)
            FormDivider()
            val symbol = rememberSymbolStyle()
            Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
                if (symbol.leads) Text(symbol.text, Modifier.padding(start = 17.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                Box(Modifier.weight(1f)) {
                    FormTextField(limit, { t -> if (t.all { it.isDigit() || it == ',' || it == '.' }) limit = normalizeAmountInput(t) }, stringResource(R.string.editors_no_limit), keyboardType = androidx.compose.ui.text.input.KeyboardType.Decimal)
                }
                if (!symbol.leads) Text(symbol.text, Modifier.padding(end = 17.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        FormSection(stringResource(R.string.editors_assignment)) {
            Box(Modifier.padding(horizontal = 13.dp, vertical = 14.dp)) {
                AreaRow(activeHouseholds(snapshot), household, locked = existing != null) { household = it }
            }
        }
        FormSection(stringResource(R.string.editors_appearance)) {
            Column(Modifier.padding(horizontal = 17.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.editors_icon), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (allIcons) IconPickerSheet(icon, color, { icon = it }) { allIcons = false }
                androidx.compose.foundation.layout.FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp), maxItemsInEachRow = 5, modifier = Modifier.fillMaxWidth()) {
                    for (name in Icons2.budgetFeatured) {
                        val on = name == icon
                        Box(
                            Modifier.size(52.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                                .background(if (on) accent.copy(alpha = 0.18f) else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f))
                                .let { if (on) it.border(2.dp, accent, androidx.compose.foundation.shape.RoundedCornerShape(12.dp)) else it }
                                .clickable { icon = name },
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
            Column(Modifier.padding(horizontal = 17.dp, vertical = 14.dp)) { EditorColorPicker(color) { color = it } }
        }
        FormSection(null, footer = stringResource(R.string.editors_includes_footer)) {
            FormRow(stringResource(R.string.editors_count_fixed)) { Switch(checked = includes, onCheckedChange = { includes = it }) }
        }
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
    goalEditor?.let { GoalEditor(it, snapshot, repo) { goalEditor = null } }
    EditorPage(
        title = stringResource(if (isPlan) R.string.editors_installments else R.string.editors_fixed_costs),
        currency = areaCurrency,
        problem = costProblem, onProblemDismissed = { costProblem = null },
        values = EditorValues(
            title, EditorValues.amount(amount, value), isPlan, frequency, schedule, anchor, automatic, reminder, paused, pauseUntil, note,
            budgetId, household, mode, EditorValues.amount(rateText, parseTypedAmount(rateText)), countText, paidText.toIntOrNull() ?: 0,
        ),
        onClose = onClose,
        saveEnabled = title.isNotBlank() && value != null && value.signum() > 0 && (!isPlan || form.isComplete),
        onSave = {
            // Ein automatischer Eintrag bucht beim Speichern fällige Termine; das gehört nicht auf den UI-Thread.
            if (!savingCost) {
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
                    } catch (error: AreaMoveError) {
                        costProblem = error.message
                        savingCost = false
                    }
                }
            }
        },
        onDelete = existing?.let { { repo.deleteFixedCost(it.id); onClose() } },
        busy = savingCost,
        deleteTitle = stringResource(R.string.editors_delete_fixed_cost),
        deleteText = fixedCostDeletionText(existing?.title.orEmpty()),
    ) {
        if (existing == null) Segmented(listOf(false to stringResource(R.string.editors_ongoing), true to stringResource(R.string.editors_installment_plan)), isPlan, { isPlan = it })
        FormSection(stringResource(R.string.editors_basics)) {
            FormTextField(title, { title = it }, stringResource(R.string.editors_label), autoCorrect = false)
            FormDivider()
            if (isPlan) Text(stringResource(R.string.editors_total_amount), Modifier.fillMaxWidth().padding(top = 12.dp), style = MaterialTheme.typography.bodySmall, color = grey, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            BigAmount(amount, keepSeparators = isPlan) { amount = it }
        }
        FormSection(stringResource(R.string.editors_area), footer = if (existing != null && activeHouseholds(snapshot).size > 1) stringResource(R.string.editors_area_on_create) else null) {
            Box(Modifier.padding(horizontal = 13.dp, vertical = 14.dp)) {
                AreaRow(activeHouseholds(snapshot), household, locked = existing != null) { household = it; budgetId = null }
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
        FormSection(stringResource(R.string.editors_schedule)) {
            // Ratenzahlungen sind monatlich.
            if (!isPlan) {
                FormRow(stringResource(R.string.editors_frequency)) { MenuFormValue(Frequency.entries.map { it to it.title }, frequency) { frequency = it } }
                FormDivider()
            }
            if (isPlan || frequency.months != null) {
                FormRow(stringResource(R.string.editors_booking_day)) { MenuFormValue(Schedule.entries.map { it to it.title }, schedule) { schedule = it } }
                FormDivider()
            }
            if (isPlan && existing == null) FormRow(stringResource(R.string.editors_next_installment_on)) { DatePill(start, earliest = today) { anchor = it } }
            else FormRow(stringResource(R.string.editors_start_date)) { DatePill(anchor) { anchor = it } }
        }
        val budgets = snapshot.budgets.filter { it.householdId == household && !it.isArchived }
        FormSection(stringResource(R.string.editors_assignment)) {
            FormRow(stringResource(R.string.editors_budget)) {
                MenuFormValue(listOf<Pair<String?, String>>(null to stringResource(R.string.editors_no_budget)) + budgets.map { it.id to it.name }, budgetId) { budgetId = it }
            }
        }
        FormSection(stringResource(R.string.editors_transaction)) {
            FormRow(stringResource(R.string.editors_book_automatically)) { Switch(checked = automatic, onCheckedChange = { automatic = it }) }
            if (!automatic) {
                FormDivider()
                FormRow(stringResource(R.string.editors_remind)) { Switch(checked = reminder, onCheckedChange = { reminder = it }) }
                Text(stringResource(R.string.editors_remind_footer), Modifier.padding(horizontal = 17.dp).padding(bottom = 14.dp), style = MaterialTheme.typography.bodySmall, color = grey)
            }
            FormDivider()
            FormTextField(note, { note = it }, stringResource(R.string.editors_note_optional), singleLine = false)
        }
        if (existing != null && !isPlan) {
            val linked = snapshot.goals.firstOrNull { it.fixedCostId == existing.id && !it.isArchived }
            FormSection(stringResource(R.string.editors_savings), footer = if (linked == null) stringResource(R.string.editors_savings_footer) else null) {
                SettingsAction(Icons2.of("banknote"), stringResource(if (linked != null) R.string.editors_edit_goal else R.string.editors_create_goal)) {
                    goalEditor = Editor.Saving(linked, existing.householdId, fromFixed = if (linked == null) existing else null)
                }
            }
        }
        FormSection(stringResource(R.string.editors_pause)) {
            FormRow(stringResource(if (isPlan) R.string.editors_pause_plan else R.string.editors_pause_fixed)) { Switch(checked = paused, onCheckedChange = { paused = it }) }
            if (paused) {
                FormDivider()
                FormRow(stringResource(R.string.editors_paused_until)) { DatePill(pauseUntil) { pauseUntil = it } }
                Text(stringResource(if (isPlan) R.string.editors_pause_plan_footer else R.string.editors_pause_fixed_footer), Modifier.padding(horizontal = 17.dp).padding(bottom = 14.dp), style = MaterialTheme.typography.bodySmall, color = grey)
            }
        }
    }
}

/** Betrag als Zeile: Beschriftung links, Eingabe und Währungszeichen rechts. */
/** Ziffern mit höchstens einem Trennzeichen und zwei Nachkommastellen. */
internal fun isAmountInput(text: String): Boolean {
    if (!text.all { it.isDigit() || it == ',' || it == '.' }) return false
    val parts = text.split(',', '.')
    return parts.size <= 2 && (parts.getOrNull(1)?.length ?: 0) <= 2
}

@Composable
private fun AmountFormRow(label: String, value: String, onChange: (String) -> Unit, placeholder: String = AmountInputText.placeholder()) {
    val symbol = rememberSymbolStyle()
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(end = 17.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f).padding(start = 17.dp))
        if (symbol.leads) Text(symbol.text, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Box(Modifier.width(90.dp)) {
            FormTextField(value, { t -> if (isAmountInput(t)) onChange(normalizeAmountInput(t)) }, placeholder, keyboardType = androidx.compose.ui.text.input.KeyboardType.Decimal)
        }
        if (!symbol.leads) Text(symbol.text, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** Wert mit Auf-Ab-Pfeil, tippen öffnet ein Menü. */
@Composable
private fun <T> MenuFormValue(options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit) {
    MenuValue(
        options.map { Triple<T, String, @Composable (() -> Unit)?>(it.first, it.second, null) }, selected,
        // Wie iOS: Der gewählte Wert steht in der Akzentfarbe.
        valueContent = { Text(options.firstOrNull { it.first == selected }?.second ?: "", color = MaterialTheme.colorScheme.primary, maxLines = 1) },
        onSelect = onSelect,
    )
}

/** Symbol und Farbe wie im iOS-Abschnitt „Darstellung“. */
@Composable
private fun AppearanceSection(icon: String, color: String, onIcon: (String) -> Unit, onColor: (String) -> Unit) {
    var allIcons by remember { mutableStateOf(false) }
    val accent = hex(color)
    FormSection(stringResource(R.string.editors_appearance)) {
        Column(Modifier.padding(horizontal = 17.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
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
        Column(Modifier.padding(horizontal = 17.dp, vertical = 14.dp)) { EditorColorPicker(color, onColor) }
    }
}

// MARK: - Sparen

@Composable
fun GoalEditor(editor: Editor.Saving, snapshot: Snapshot, repo: Repository, onClose: () -> Unit) {
    val existing = editor.existing
    val fixed = editor.fromFixed
    var household by remember { mutableStateOf(existing?.householdId ?: fixed?.householdId ?: editor.household ?: activeHouseholds(snapshot).first().id) }
    var name by remember { mutableStateOf(existing?.name ?: fixed?.title.orEmpty()) }
    val reserve = existing?.isReserve ?: editor.asReserve
    var target by remember { mutableStateOf(existing?.targetAmount?.let(::amountText) ?: fixed?.amount?.let(::amountText).orEmpty()) }
    var hasDate by remember { mutableStateOf(existing?.targetDate != null) }
    var targetDate by remember { mutableStateOf(existing?.targetDate ?: LocalDate.now().plusYears(1)) }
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
    val goalBudgets = snapshot.budgets.filter { it.householdId == household && !it.isArchived }
    val chosenBudget = goalBudgets.firstOrNull { it.id == budgetId }
    val targetValue = parseAmount(target)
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
            automatic, note, budgetId, fixedCostId, icon, color, household,
        ),
        onClose = onClose,
        saveEnabled = name.isNotBlank() && (reserve || (targetValue != null && targetValue.signum() > 0)),
        onSave = {
            // Ein automatischer Plan bucht beim Speichern fällige Termine; das gehört nicht auf den UI-Thread.
            if (!saving) {
                saving = true
                scope.launch {
                    try {
                        withContext(Dispatchers.IO) {
                            repo.saveGoal(
                                existing, household, name, reserve, if (reserve) null else targetValue, if (hasDate && !reserve) targetDate else null,
                                parseAmount(contribution) ?: BigDecimal.ZERO, icon, color, automatic, anchor, frequency, schedule,
                                fixedCostId, if (chosenBudget != null) chosenBudget.id else null, true, note, true,
                            )
                        }
                        onClose()
                    } catch (error: AreaMoveError) {
                        goalProblem = error.message
                        saving = false
                    }
                }
            }
        },
        onDelete = existing?.let { { repo.deleteGoal(it.id); onClose() } },
        busy = saving,
        deleteTitle = stringResource(if (reserve) R.string.editors_delete_reserve else R.string.editors_delete_goal),
        deleteText = goalDeletionText(existing?.name.orEmpty(), reserve),
    ) {
        FormSection(stringResource(R.string.editors_preview)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                SquareBadge(icon, color, 48)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(name.trim().ifEmpty { stringResource(R.string.editors_goal_name) }, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                    Text(
                        stringResource(
                            if (!reserve) (if (automatic) R.string.editors_goal_auto else R.string.editors_goal_manual)
                            else (if (automatic) R.string.editors_reserve_auto else R.string.editors_reserve_manual),
                        ),
                        style = MaterialTheme.typography.bodySmall, color = grey,
                    )
                }
                Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(areaMoney(BigDecimal.ZERO), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    if (!reserve && targetValue != null && targetValue.signum() > 0) Text(stringResource(R.string.editors_of_target, areaMoney(targetValue)), style = MaterialTheme.typography.bodySmall, color = grey)
                }
            }
        }
        FormSection(stringResource(if (reserve) R.string.editors_free_reserve else R.string.editors_savings_goal), footer = ScreenTexts.goalFootnote(reserve)) {
            FormTextField(name, { name = it }, stringResource(R.string.editors_label), autoCorrect = false)
            if (!reserve) {
                FormDivider()
                AmountFormRow(stringResource(R.string.editors_target_amount), target, { target = it }, stringResource(R.string.editors_no_target))
                FormDivider()
                FormRow(stringResource(R.string.editors_set_target_date)) { Switch(checked = hasDate, onCheckedChange = { hasDate = it }) }
                if (hasDate) {
                    FormDivider()
                    FormRow(stringResource(R.string.editors_target_date)) { DatePill(targetDate) { targetDate = it } }
                }
            }
        }
        FormSection(stringResource(R.string.editors_area)) {
            Box(Modifier.padding(horizontal = 13.dp, vertical = 14.dp)) {
                AreaRow(activeHouseholds(snapshot), household, locked = existing != null) { household = it; budgetId = null }
            }
        }
        AppearanceSection(icon, color, { icon = it }, { color = it })
        FormSection(stringResource(R.string.editors_schedule)) {
            FormRow(stringResource(R.string.editors_save_automatically)) { Switch(checked = automatic, onCheckedChange = { automatic = it }) }
            if (automatic) {
                FormDivider()
                AmountFormRow(stringResource(R.string.editors_savings_amount), contribution, { contribution = it })
                FormDivider()
                FormRow(stringResource(R.string.editors_frequency)) { MenuFormValue(Frequency.entries.map { it to it.title }, frequency) { frequency = it } }
                if (frequency.months != null) {
                    FormDivider()
                    FormRow(stringResource(R.string.editors_booking_day)) { MenuFormValue(Schedule.entries.map { it to it.title }, schedule) { schedule = it } }
                }
                FormDivider()
                FormRow(stringResource(R.string.editors_start_date)) { DatePill(anchor) { anchor = it } }
            }
        }
        if (!reserve) FormSection(stringResource(R.string.editors_goal), footer = stringResource(R.string.editors_goal_fixed_footer)) {
            FormRow(stringResource(R.string.editors_fixed_costs)) {
                MenuValue(
                    listOf<Triple<String?, String, @Composable (() -> Unit)?>>(Triple(null, stringResource(R.string.editors_no_fixed_costs), null)) +
                        availableFixed.map { c -> Triple<String?, String, @Composable (() -> Unit)?>(c.id, c.title) { Icon(Icons.Filled.EventRepeat, null, modifier = Modifier.size(20.dp)) } },
                    fixedCostId,
                    valueContent = {
                        Text(chosenFixed?.title ?: stringResource(R.string.editors_no_fixed_costs), color = if (chosenFixed == null) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                    },
                    onSelect = { id ->
                        if (id != fixedCostId) {
                            fixedCostId = id
                            prefillFrom = availableFixed.firstOrNull { it.id == id }
                        }
                    },
                )
            }
        }
        FormSection(
            stringResource(R.string.editors_assignment), footer = stringResource(R.string.editors_goal_budget_footer),
        ) {
            FormRow(stringResource(R.string.editors_budget)) {
                MenuValue(
                    listOf<Triple<String?, String, @Composable (() -> Unit)?>>(Triple(null, stringResource(R.string.editors_no_budget), null)) +
                        goalBudgets.map { b -> Triple<String?, String, @Composable (() -> Unit)?>(b.id, b.name) { Icon(Icons2.of(b.iconName), null, tint = hex(b.colorHex), modifier = Modifier.size(20.dp)) } },
                    budgetId,
                    valueContent = {
                        if (chosenBudget != null) {
                            Icon(Icons2.of(chosenBudget.iconName), null, tint = hex(chosenBudget.colorHex), modifier = Modifier.size(18.dp))
                            Text(chosenBudget.name, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                        } else Text(stringResource(R.string.editors_no_budget), color = MaterialTheme.colorScheme.primary, maxLines = 1)
                    },
                    onSelect = { budgetId = it },
                )
            }
        }
        FormSection(stringResource(R.string.editors_note)) { FormTextField(note, { note = it }, stringResource(R.string.editors_optional), singleLine = false, minHeight = 80) }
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
    var error by remember { mutableStateOf<String?>(null) }
    val chosen = budgets.firstOrNull { it.id == budgetId }
    val value = parseAmount(amount)
    EditorPage(
        title = stringResource(if (withdraw) R.string.editors_withdrawal else R.string.editors_deposit),
        currency = snapshot.household(goal.householdId)?.currency,
        values = EditorValues(EditorValues.amount(amount), date, note, budgetId),
        onClose = onClose,
        saveEnabled = value != null && value.signum() > 0,
        onSave = {
            if (withdraw && !repo.withdrawalAllowed(goal, value!!)) {
                error = de.pasukistudio.elyrabudget.Texts.s(R.string.editors_withdrawal_too_high)
            } else {
                repo.addContribution(goal, if (withdraw) value!!.negate() else value!!, date, note, budgetId)
                onClose()
            }
        },
    ) {
        FormSection(stringResource(R.string.editors_savings_goal)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                SquareBadge(goal.iconName, goal.colorHex, 44)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(goal.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                    Text(stringResource(R.string.editors_saved_so_far, areaMoney(goal.saved)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            FormDivider()
            AmountFormRow(stringResource(R.string.editors_amount), amount, { amount = it })
            FormDivider()
            FormRow(stringResource(R.string.editors_date)) { DatePill(date) { date = it } }
            FormDivider()
            FormTextField(note, { note = it }, stringResource(R.string.editors_note_optional), singleLine = false)
        }
        FormSection(
            null,
            footer = stringResource(if (withdraw) R.string.editors_withdrawal_footer else R.string.editors_deposit_footer),
        ) {
            FormRow(stringResource(if (withdraw) R.string.editors_credit_budget else R.string.editors_deduct_budget)) {
                MenuValue(
                    listOf<Triple<String?, String, @Composable (() -> Unit)?>>(Triple(null, stringResource(R.string.editors_no_budget), null)) +
                        budgets.map { b -> Triple<String?, String, @Composable (() -> Unit)?>(b.id, b.name) { Icon(Icons2.of(b.iconName), null, tint = hex(b.colorHex), modifier = Modifier.size(20.dp)) } },
                    budgetId,
                    valueContent = {
                        if (chosen != null) {
                            Icon(Icons2.of(chosen.iconName), null, tint = hex(chosen.colorHex), modifier = Modifier.size(18.dp))
                            Text(chosen.name, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                        } else Text(stringResource(R.string.editors_no_budget), color = MaterialTheme.colorScheme.primary, maxLines = 1)
                    },
                    onSelect = { budgetId = it },
                )
            }
        }
    }
    error?.let { message ->
        AlertDialog(
            onDismissRequest = { error = null },
            title = { Text(stringResource(R.string.editors_not_possible)) },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = { error = null }) { Text(stringResource(R.string.editors_ok)) } },
        )
    }
}

// MARK: - Bereich

@Composable
fun AreaEditor(editor: Editor.Area, snapshot: Snapshot, vm: de.pasukistudio.elyrabudget.AppViewModel, onClose: () -> Unit) {
    val repo = vm.repo
    var sharing by remember { mutableStateOf(false) }
    val existing = editor.existing
    val month = editor.month ?: java.time.YearMonth.now()
    val currentOverride = existing?.let { snapshot.allocations[it.id to month] }
    var name by remember { mutableStateOf(existing?.name.orEmpty()) }
    var budget by remember { mutableStateOf(existing?.standardMonthlyBudget?.takeIf { it.signum() > 0 }?.let(::amountText).orEmpty()) }
    var override by remember { mutableStateOf(currentOverride?.let(::amountText).orEmpty()) }
    var icon by remember { mutableStateOf(existing?.iconName ?: "person.2.fill") }
    var color by remember { mutableStateOf(existing?.colorHex ?: Repository.BRAND_HEX) }
    var green by remember { mutableStateOf(existing?.greenThreshold ?: 70) }
    var orange by remember { mutableStateOf(existing?.orangeThreshold ?: 100) }
    var roundUp by remember { mutableStateOf(existing?.roundUpEnabled ?: false) }
    var confirmRoundUp by remember { mutableStateOf(false) }
    var allIcons by remember { mutableStateOf(false) }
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
            name, icon, color, EditorValues.amount(budget), EditorValues.amount(override), green, orange, roundUp,
            // Die vorgeschlagene Standardwährung zu bestätigen ist keine Änderung.
            currencyCode.takeIf { it != (existing?.currency ?: own) },
        ),
        onClose = onClose,
        saveEnabled = name.isNotBlank() && !nameTaken,
        onSave = {
            try {
                val id = repo.saveHousehold(
                    existing, name, icon, color, parseAmount(budget) ?: BigDecimal.ZERO,
                    currency = AreaCurrencyForm.saved(existing, currencyCode, own, currencyLock),
                )
                repo.saveAreaOptions(id, green, orange.coerceAtLeast(green + 1), roundUp)
                if (existing != null) repo.setMonthlyBudget(id, month, parseAmount(override))
                onClose()
            } catch (error: AreaCurrencyLocked) {
                problem = error.message
            }
        },
    ) {
        val grey = MaterialTheme.colorScheme.onSurfaceVariant
        FormSection(stringResource(R.string.editors_area), footer = if (keepsName) stringResource(R.string.editors_keeps_name) else if (nameTaken) stringResource(R.string.editors_name_taken) else null) {
            if (keepsName) FormRow(stringResource(R.string.editors_label)) { Text(name, color = grey) }
            else FormTextField(name, { name = it }, stringResource(R.string.editors_label), autoCorrect = false)
        }
        if (existing != null) {
            FormSection(stringResource(R.string.editors_sharing)) {
                FormRow(stringResource(R.string.editors_share_members), onClick = { sharing = true }) {
                    Icon(Icons.Filled.Group, null, tint = MaterialTheme.colorScheme.primary)
                }
            }
        }
        FormSection(
            stringResource(R.string.currencyui_currency),
            footer = currencyLock?.text ?: stringResource(R.string.currencyui_currency_footer),
        ) {
            val known = AreaCurrencyForm.isKnown(chosenCurrency)
            FormRow(stringResource(R.string.currencyui_currency)) {
                val options = AreaCurrencyForm.choices(chosenCurrency, own)
                if (currencyLock != null || !known) Text(Currencies.title(chosenCurrency), color = grey)
                else MenuFormValue(options.map { it to Currencies.title(it) }, chosenCurrency) { currencyCode = it }
            }
        }
        val symbol = rememberSymbolStyle()
        FormSection(stringResource(R.string.editors_default_budget), footer = stringResource(R.string.editors_default_footer)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 17.dp, end = 17.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.editors_each_month), Modifier.weight(1f))
                if (symbol.leads) Text(symbol.text, color = grey)
                Box(Modifier.width(160.dp)) {
                    FormTextField(budget, { t -> if (t.all { it.isDigit() || it == ',' || it == '.' }) budget = normalizeAmountInput(t) }, stringResource(R.string.editors_no_allowance), keyboardType = androidx.compose.ui.text.input.KeyboardType.Decimal)
                }
                if (!symbol.leads) Text(symbol.text, color = grey)
            }
        }
        if (existing != null) {
            FormSection(stringResource(R.string.editors_budget_this_month), footer = stringResource(R.string.editors_budget_this_month_footer, monthTitle(month))) {
                Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 17.dp, end = 17.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.editors_custom_amount, monthTitle(month)), Modifier.weight(1f))
                    if (symbol.leads) Text(symbol.text, color = grey)
                    Box(Modifier.width(130.dp)) {
                        FormTextField(override, { t -> if (t.all { it.isDigit() || it == ',' || it == '.' }) override = normalizeAmountInput(t) }, stringResource(R.string.editors_default), keyboardType = androidx.compose.ui.text.input.KeyboardType.Decimal)
                    }
                    if (!symbol.leads) Text(symbol.text, color = grey)
                }
                FormDivider()
                if (override.isNotBlank()) Text(stringResource(R.string.editors_use_default), Modifier.fillMaxWidth().clickable { override = "" }.padding(17.dp), color = MaterialTheme.colorScheme.primary)
                else Text(stringResource(R.string.editors_default_in_use), Modifier.padding(17.dp), style = MaterialTheme.typography.bodySmall, color = grey)
            }
        }
        FormSection(stringResource(R.string.editors_budget_status), footer = ScreenTexts.budgetStatusFootnote(green, orange)) {
            StepperRow(stringResource(R.string.editors_green_up_to), stringResource(R.string.editors_percent, green), Ios.green(), { green = (green - 1).coerceAtLeast(1) }, { green = (green + 1).coerceAtMost(orange - 1) })
            FormDivider()
            StepperRow(stringResource(R.string.editors_orange_up_to), stringResource(R.string.editors_percent, orange), Ios.orange(), { orange = (orange - 1).coerceAtLeast(green + 1) }, { orange += 1 })
            FormDivider()
            FormRow(stringResource(R.string.editors_red_from)) { Text(stringResource(R.string.editors_percent, orange + 1), color = Ios.red()) }
        }
        FormSection(stringResource(R.string.editors_automatic_saving)) {
            FormRow(stringResource(R.string.editors_round_up)) { Switch(checked = roundUp, onCheckedChange = { if (it) confirmRoundUp = true else roundUp = false }) }
            Text(ScreenTexts.ROUND_UP_FOOTNOTE, Modifier.padding(horizontal = 17.dp).padding(bottom = 14.dp), style = MaterialTheme.typography.bodySmall, color = grey)
        }
        // Wie iOS: dieselbe Auswahl wie bei Budgets, erst die häufigen Symbole, dann „Weitere Icons“.
        AppearanceSection(icon, color, { icon = it }, { color = it })
        if (existing != null) {
            val isLast = !existing.isArchived && snapshot.households.count { !it.isArchived } <= 1
            val permanent = vm.areas.isPermanent(existing.id)
            FormSection(null, footer = if (isLast && !permanent) stringResource(R.string.editors_last_area) else null) {
                Column {
                    if (!permanent && !existing.isArchived) {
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
    if (confirmRoundUp) {
        AlertDialog(
            onDismissRequest = { confirmRoundUp = false },
            title = { Text(stringResource(R.string.editors_round_up_title)) },
            text = { Text(stringResource(R.string.editors_round_up_message)) },
            confirmButton = { TextButton(onClick = { confirmRoundUp = false; roundUp = true }) { Text(stringResource(R.string.editors_round_up_enable)) } },
            dismissButton = { TextButton(onClick = { confirmRoundUp = false }) { Text(stringResource(R.string.editors_cancel)) } },
        )
    }
}

@Composable
private fun StepperRow(label: String, value: String, tint: androidx.compose.ui.graphics.Color, onMinus: () -> Unit, onPlus: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 17.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Text(value, color = tint, modifier = Modifier.padding(end = 14.dp))
        Row(Modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(9.dp)).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f))) {
            Text("−", Modifier.clickable(onClick = onMinus).padding(horizontal = 16.dp, vertical = 6.dp), style = MaterialTheme.typography.titleMedium)
            Box(Modifier.width(1.dp).height(20.dp).align(Alignment.CenterVertically).background(MaterialTheme.colorScheme.outline))
            Text("+", Modifier.clickable(onClick = onPlus).padding(horizontal = 16.dp, vertical = 6.dp), style = MaterialTheme.typography.titleMedium)
        }
    }
}

@Composable
fun MonthlyBudgetEditor(editor: Editor.MonthlyBudget, snapshot: Snapshot, repo: Repository, onClose: () -> Unit) {
    val current = snapshot.allocations[editor.household.id to editor.month]
    var amount by remember { mutableStateOf(current?.let(::amountText).orEmpty()) }
    EditorPage(
        title = stringResource(R.string.editors_budget_for, monthTitle(editor.month)),
        currency = (snapshot.household(editor.household.id) ?: editor.household).currency,
        values = EditorValues(EditorValues.amount(amount)),
        onClose = onClose,
        saveEnabled = parseAmount(amount) != null,
        onSave = {
            repo.setMonthlyBudget(editor.household.id, editor.month, parseAmount(amount))
            onClose()
        },
        onDelete = current?.let { { repo.setMonthlyBudget(editor.household.id, editor.month, null); onClose() } },
        deleteText = stringResource(R.string.editors_month_uses_default),
    ) {
        Text(stringResource(R.string.editors_month_intro, editor.household.name), color = MaterialTheme.colorScheme.onSurfaceVariant)
        AmountField(stringResource(R.string.editors_budget), amount, { amount = it })
    }
}

// MARK: - Beleg

@Composable
fun ReceiptSection(vm: de.pasukistudio.elyrabudget.AppViewModel, household: String, transaction: String, path: String?, onChange: (String?) -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    var bytes by remember(path) { mutableStateOf<ByteArray?>(null) }
    var loading by remember(path) { mutableStateOf(path != null) }
    var problem by remember { mutableStateOf<String?>(null) }
    androidx.compose.runtime.LaunchedEffect(path) {
        if (path != null) {
            loading = true
            bytes = vm.loadReceipt(household, transaction, path)
            loading = false
        }
    }
    fun take(data: ByteArray?) {
        if (data == null) return
        val newPath = vm.addReceipt(household, transaction, data)
        if (newPath == null) problem = de.pasukistudio.elyrabudget.Texts.s(R.string.editors_receipt_too_large) else { problem = null; onChange(newPath) }
    }
    val picker = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.GetContent()) { uri ->
        uri?.let { take(context.contentResolver.openInputStream(it)?.use { stream -> stream.readBytes() }) }
    }
    val gallery = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia()) { uri ->
        uri?.let { take(context.contentResolver.openInputStream(it)?.use { stream -> stream.readBytes() }) }
    }
    val pro by vm.isPro.collectAsState()
    var cameraFile by remember { mutableStateOf<java.io.File?>(null) }
    val camera = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.TakePicture()) { ok ->
        val file = cameraFile
        if (ok && file != null) take(file.readBytes())
        file?.delete()
    }
    if (path != null) {
        val data = bytes
        val bitmap = remember(data) { data?.let { android.graphics.BitmapFactory.decodeByteArray(it, 0, it.size) } }
        when {
            loading -> Text(stringResource(R.string.editors_receipt_loading), color = MaterialTheme.colorScheme.onSurfaceVariant)
            bitmap != null -> androidx.compose.foundation.Image(
                bitmap = bitmap.asImageBitmap(), contentDescription = stringResource(R.string.editors_receipt),
                modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
            )
            data != null -> Text(stringResource(R.string.editors_receipt_pdf), color = MaterialTheme.colorScheme.onSurfaceVariant)
            else -> Text(stringResource(R.string.editors_receipt_unavailable), color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    var menu by remember { mutableStateOf(false) }
    var confirmRemoval by remember { mutableStateOf(false) }
    if (confirmRemoval) androidx.compose.material3.AlertDialog(
        onDismissRequest = { confirmRemoval = false },
        title = { Text(ReceiptTexts.REMOVE_TITLE) },
        text = { Text(ReceiptTexts.REMOVE_MESSAGE) },
        confirmButton = {
            androidx.compose.material3.TextButton(onClick = { confirmRemoval = false; onChange(null) }) {
                Text(ReceiptTexts.REMOVE, color = MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { androidx.compose.material3.TextButton(onClick = { confirmRemoval = false }) { Text(stringResource(R.string.editors_cancel)) } },
    )
    Box {
        val tone = androidx.compose.material3.ButtonDefaults.filledTonalButtonColors(
            containerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.15f), contentColor = MaterialTheme.colorScheme.primary,
        )
        androidx.compose.material3.FilledTonalButton(
            onClick = { if (path != null) confirmRemoval = true else if (pro) menu = true else vm.paywallFeature.value = ReceiptTexts.PRO_FEATURE },
            colors = tone, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), shape = androidx.compose.foundation.shape.RoundedCornerShape(24.dp),
        ) {
            Icon(if (path != null) Icons.Filled.Delete else if (pro) Icons2.of("paperclip") else Icons.Filled.Lock, null, modifier = Modifier.size(18.dp))
            Text(ReceiptTexts.buttonTitle(path != null, pro), Modifier.weight(1f).padding(start = 8.dp), maxLines = 1)
        }
        androidx.compose.material3.DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.editors_camera)) }, leadingIcon = { Icon(Icons2.of("camera"), null, tint = MaterialTheme.colorScheme.primary) }, onClick = {
                menu = false
                val file = java.io.File(context.cacheDir, "camera").apply { mkdirs() }.let { java.io.File(it, "${java.util.UUID.randomUUID()}.jpg") }
                cameraFile = file
                camera.launch(androidx.core.content.FileProvider.getUriForFile(context, context.packageName + ".files", file))
            })
            androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.editors_gallery)) }, leadingIcon = { Icon(Icons2.of("photo.on.rectangle"), null, tint = MaterialTheme.colorScheme.primary) }, onClick = {
                menu = false
                gallery.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageOnly))
            })
            androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.editors_files)) }, leadingIcon = { Icon(Icons2.of("folder"), null, tint = MaterialTheme.colorScheme.primary) }, onClick = { menu = false; picker.launch("*/*") })
        }
    }
    problem?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
}

/** Monatsbetrag, der die Fixkosten bis zum nächsten Termin ansammelt, wie in der iOS-App. */
fun recommendedContribution(cost: FixedCost, today: LocalDate = LocalDate.now()): BigDecimal {
    val due = cost.nextDueDate(today) ?: return cost.amount
    val months = java.time.temporal.ChronoUnit.MONTHS.between(
        java.time.YearMonth.from(today), java.time.YearMonth.from(due),
    ).toInt().coerceAtLeast(1)
    return cost.amount.divide(BigDecimal(months), 2, java.math.RoundingMode.HALF_UP)
}
