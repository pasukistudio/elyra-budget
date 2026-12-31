package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.AreaMoveChoices
import de.pasukistudio.elyrabudget.data.AreaMoveError
import de.pasukistudio.elyrabudget.data.BudgetChoice
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import java.time.LocalDate
import java.util.Collections
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Was zum Speichern noch fehlt (iOS `MissingInput`); null, wenn nichts fehlt. `label` für Fixkosten statt Buchungen. */
internal fun missingInput(amount: Boolean, title: Boolean, label: Boolean = false): String? = when {
    amount && title -> Texts.s(if (label) R.string.sheets_missing_amount_label else R.string.editors_missing_both)
    amount -> Texts.s(R.string.editors_missing_amount)
    title -> Texts.s(if (label) R.string.sheets_missing_label else R.string.editors_missing_title)
    else -> null
}

/** Eine gelesene Belegdatei mit ihrem Namen, falls sie einen hat. */
internal class PickedReceipt(val data: ByteArray, val name: String? = null)

@Composable
fun TransactionEditor(editor: Editor.Transaction, snapshot: Snapshot, vm: AppViewModel, onClose: () -> Unit) {
    val repo = vm.repo
    val scope = rememberCoroutineScope()
    val existing = editor.existing
    val transactionId = remember { existing?.id ?: UUID.randomUUID().toString().lowercase() }
    var title by remember { mutableStateOf(existing?.title ?: editor.payment?.title.orEmpty()) }
    var amount by remember { mutableStateOf((existing?.amount ?: editor.amount)?.let(::amountText).orEmpty()) }
    var type by remember { mutableStateOf(existing?.type ?: editor.type) }
    var date by remember { mutableStateOf(existing?.date ?: editor.day ?: LocalDate.now()) }
    var note by remember { mutableStateOf(existing?.note ?: editor.payment?.note.orEmpty()) }
    var choice by remember {
        val area = existing?.householdId ?: editor.household ?: activeHouseholds(snapshot).first().id
        val given = existing?.budgetId ?: editor.budgetId
        mutableStateOf(
            if (existing != null || given != null || type == TransactionType.INCOME) BudgetChoice(area, given)
            else BudgetChoice.proposing(area, vm.settings.lastUsedBudget(area, snapshot.budgets)),
        )
    }
    val household = choice.area
    var receiptPath by remember { mutableStateOf(existing?.receiptPath) }
    var confirmingMove by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }

    // Belege, die in diesem Editor neu entstanden sind; was nicht gespeichert wird, fliegt beim Schließen raus.
    val addedReceipts = remember { Collections.synchronizedList(mutableListOf<String>()) }
    var savedReceipt by remember { mutableStateOf<String?>(null) }
    val left = remember { AtomicBoolean(false) }
    DisposableEffect(Unit) {
        onDispose {
            left.set(true)
            addedReceipts.toList().filter { it != savedReceipt }.forEach(vm::discardReceipt)
        }
    }
    // Lesen und Verkleinern dauern; so lange warten Speichern und die Wahl des Bereichs.
    var attaching by remember { mutableStateOf(false) }
    fun attach(area: String, read: () -> PickedReceipt?) {
        attaching = true
        scope.launch {
            val (path, failure) = withContext(Dispatchers.IO) {
                val picked = runCatching(read).getOrNull()
                val path = picked?.let { runCatching { vm.addReceipt(area, transactionId, it.data, it.name) }.getOrNull() }
                if (path != null) {
                    addedReceipts += path
                    if (left.get()) vm.discardReceipt(path)
                }
                val tooLarge = picked != null && picked.data.size > ReceiptPath.SIZE_LIMIT && ReceiptPath.contentType(picked.data) == "application/pdf"
                path to if (tooLarge) R.string.sheets_receipt_too_large else R.string.sheets_receipt_failed
            }
            if (path != null) receiptPath = path else problem = Texts.s(failure)
            attaching = false
        }
    }
    // Das mitgebrachte Foto wird wie ein hier gewähltes angehängt.
    LaunchedEffect(Unit) { editor.receipt?.let { photo -> attach(household) { PickedReceipt(photo) } } }
    // Ein geteilter Beleg braucht Pro; ohne wartet er, falls die Person es aus diesem Editor kauft.
    val pro by vm.isPro.collectAsState()
    var sharedAttached by remember { mutableStateOf(false) }
    LaunchedEffect(pro) {
        val shared = editor.payment?.receipt
        if (!pro || shared == null || sharedAttached || receiptPath != null) return@LaunchedEffect
        sharedAttached = true
        attach(household) { PickedReceipt(shared.readBytes()) }
    }
    // Eine Zahlung ginge beim Schließen verloren: Dort fragt der Editor auch ohne Änderung nach.
    var held by remember { mutableStateOf(false) }
    val areaCurrency = snapshot.household(household)?.currency
    LaunchedEffect(areaCurrency) {
        val payment = editor.payment ?: return@LaunchedEffect
        held = true
        if (areaCurrency != null) amount = amountAfterAreaChange(amount, payment, areaCurrency)
    }

    val value = parseAmount(amount)
    val moved = existing != null && existing.householdId != household
    // Eine bestehende Buchung geht nicht in einen Bereich mit anderer Währung.
    val areas = activeHouseholds(snapshot)
    val blockedAreas = if (existing != null) AreaMoveChoices.blocked(areas, existing.householdId) else emptySet()
    val staysInItsArea = existing?.fixedCostId != null || existing?.savingsGoalId != null

    fun save() {
        try {
            repo.saveTransaction(existing, household, choice.budgetId, title, value!!, date, note, type, receiptPath, transactionId)
        } catch (error: AreaMoveError) {
            problem = error.message
            return
        } catch (_: Exception) {
            problem = Texts.s(R.string.sheets_transaction_save_failed)
            return
        }
        if (existing == null && type != TransactionType.INCOME) vm.settings.rememberUsedBudget(household, choice.budgetId)
        savedReceipt = receiptPath
        vm.keepReceipt(receiptPath)
        // Ersetzt oder entfernt: Die alte Datei braucht niemand mehr.
        existing?.receiptPath?.takeIf { it != receiptPath }?.let(vm::releaseReceipt)
        onClose()
    }

    fun choose(area: String) {
        if (area == household || attaching) return
        choice = choice.moved(area, snapshot.budgets)
        // Der Beleg einer neuen Buchung liegt im Ordner ihres Bereichs und zieht mit um.
        val path = receiptPath
        if (existing == null && path != null) {
            receiptPath = null
            attach(area) { vm.receipts.read(path)?.let { PickedReceipt(it, ReceiptPath.filename(path)?.let(::receiptTitle)) } }
        }
    }

    if (confirmingMove) {
        AlertDialog(
            onDismissRequest = { confirmingMove = false },
            title = { Text(stringResource(R.string.editors_move_title)) },
            text = {
                Text(stringResource(R.string.editors_move_message, snapshot.householdName(household), snapshot.householdName(existing?.householdId.orEmpty())))
            },
            confirmButton = { TextButton(onClick = { confirmingMove = false; save() }) { Text(stringResource(R.string.editors_move)) } },
            dismissButton = { TextButton(onClick = { confirmingMove = false }) { Text(stringResource(R.string.editors_cancel)) } },
        )
    }
    val missing = missingInput(amount = value == null || value.signum() <= 0, title = title.isBlank())
    EditorPage(
        title = stringResource(if (existing == null) R.string.editors_new_transaction else R.string.editors_transaction),
        currency = snapshot.household(household)?.currency,
        problem = problem, onProblemDismissed = { problem = null },
        values = EditorValues(title, EditorValues.amount(amount), date, note, type, choice.chosen, household, receiptPath, held),
        onClose = onClose,
        saveEnabled = missing == null && !attaching,
        onSave = { if (moved) confirmingMove = true else save() },
        onDelete = existing?.let {
            {
                runCatching { vm.deleteTransaction(it.id) }
                    .onSuccess { deleted -> vm.undo.offer(deleted); onClose() }
                    .onFailure { problem = Texts.s(R.string.sheets_transaction_delete_failed) }
            }
        },
        deleteTitle = stringResource(R.string.editors_delete_transaction),
        deleteText = existing?.let { tx ->
            transactionDeletionText(tx.title, tx.hasReceipt, tx.hasLinkedContribution) + (
                if (tx.fixedCostId != null) " " + fixedCostBookingDeletionText(tx.fixedCostAutomatic == true || snapshot.fixedCost(tx.fixedCostId)?.automatic == true) else ""
                )
        } ?: stringResource(R.string.editors_delete_transaction_fallback),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            FormCard {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    BigAmount(amount, autoFocus = existing == null && editor.amount == null && editor.payment == null) { amount = it }
                    Segmented(
                        listOf(TransactionType.EXPENSE, TransactionType.REFUND, TransactionType.INCOME).map { it to it.title }, type,
                        { type = it; choice = choice.typed(it) },
                    )
                }
            }
            if (missing != null) Text(
                missing, Modifier.fillMaxWidth(), textAlign = TextAlign.Center, style = DesignType.footnote, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        editor.payment?.let { payment ->
            PaymentSection(payment, snapshot, vm, household, value, date, attached = receiptPath != null, onDone = onClose) { problem = it }
        }
        val typeText = stringResource(
            when (type) {
                TransactionType.EXPENSE -> R.string.editors_footer_expense
                TransactionType.REFUND -> R.string.editors_footer_refund
                TransactionType.INCOME -> R.string.editors_footer_income
            },
        )
        // Warum der Bereich feststeht oder einige fehlen.
        val areaNote = when {
            areas.size < 2 -> null
            staysInItsArea -> stringResource(R.string.editors_area_locked)
            blockedAreas.isNotEmpty() -> stringResource(R.string.currencyui_blocked_areas)
            else -> null
        }
        FormSection(null, footer = listOfNotNull(typeText, areaNote).joinToString("\n\n")) {
            // Mit einem schnellen Betrag fehlt nur noch die Beschreibung.
            FormTextField(
                title, { title = it }, stringResource(R.string.editors_description), autoCorrect = false,
                autoFocus = existing == null && editor.amount != null && editor.payment == null,
            )
            FormDivider()
            BudgetFormRow(snapshot.budgets.filter { (it.householdId == household && !it.isArchived) || it.id == existing?.budgetId && !moved }, choice.budgetId) {
                choice = choice.pick(it)
            }
            FormDivider()
            FormRow(stringResource(R.string.editors_date)) { DatePill(date) { date = it } }
            FormDivider()
            AreaFormRow(areas, snapshot.household(household), staysInItsArea, blockedAreas, ::choose)
        }
        FormSection(stringResource(R.string.editors_note)) {
            FormTextField(
                note, { note = it }, stringResource(R.string.editors_optional), singleLine = false, minLines = 2, label = stringResource(R.string.editors_note),
            )
        }
        FormSection(stringResource(R.string.sheets_receipt_pro)) {
            ReceiptRows(vm, household, transactionId, receiptPath, attaching, onPicked = { attach(household, it) }, onRemove = { receiptPath = null })
        }
    }
}
