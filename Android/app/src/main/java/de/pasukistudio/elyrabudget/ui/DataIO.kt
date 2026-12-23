package de.pasukistudio.elyrabudget.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Autorenew
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupException
import de.pasukistudio.elyrabudget.data.BackupPlan
import de.pasukistudio.elyrabudget.data.BackupService
import de.pasukistudio.elyrabudget.data.CsvImportException
import de.pasukistudio.elyrabudget.data.CsvImportResult
import de.pasukistudio.elyrabudget.data.CsvImportRow
import de.pasukistudio.elyrabudget.data.CsvImportTarget
import de.pasukistudio.elyrabudget.data.CurrencyTotals
import de.pasukistudio.elyrabudget.data.RecurringCandidate
import de.pasukistudio.elyrabudget.data.RecurringDetector
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionCsv
import de.pasukistudio.elyrabudget.data.TransactionPdf
import de.pasukistudio.elyrabudget.sync.AccountSwitch
import java.io.File
import java.text.NumberFormat
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

// MARK: - Dateien weitergeben

/** Legt die Datei im Zwischenspeicher ab und öffnet das Teilen-Fenster. */
internal fun shareFile(context: Context, name: String, bytes: ByteArray, mime: String) {
    val directory = File(context.cacheDir, "exports").also { it.mkdirs() }
    val file = File(directory, name)
    file.writeBytes(bytes)
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
    val send = Intent(Intent.ACTION_SEND).apply {
        type = mime
        putExtra(Intent.EXTRA_STREAM, uri)
        putExtra(Intent.EXTRA_SUBJECT, name)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(send, name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}

/** Öffnet das Teilen-Fenster für eine Sicherung im App-Speicher („Sicherungen“); die Person legt sie dort ab, wo sie will. */
internal fun shareBackup(context: Context, file: File) {
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
    val send = Intent(Intent.ACTION_SEND).apply {
        type = "application/json"
        putExtra(Intent.EXTRA_STREAM, uri)
        putExtra(Intent.EXTRA_SUBJECT, file.name)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(send, file.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}

private fun readBytes(context: Context, uri: Uri): ByteArray =
    context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: throw java.io.IOException(Texts.s(R.string.system_file_unreadable))

@Composable
private fun MessageDialog(title: String, text: String, onClose: () -> Unit) {
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(title) },
        text = { Text(text) },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.system_ok)) } },
    )
}

// MARK: - Menü der Buchungen

/**
 * Das Menü „…“ der Buchungen: Import und Export (CSV, PDF). Exportiert wird immer der ganze Monat des Bereichs,
 * unabhängig von Tag, Suche und Filtern der Liste.
 */
@Composable
fun TransactionsMenu(vm: AppViewModel, trigger: @Composable (open: () -> Unit) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val snapshot by vm.snapshot.collectAsState()
    val selected by vm.selectedHousehold.collectAsState()
    val month by vm.month.collectAsState()
    var open by remember { mutableStateOf(false) }
    var importResult by remember { mutableStateOf<CsvImportResult?>(null) }
    var failure by remember { mutableStateOf<Pair<String, String>?>(null) }

    val currencyCode = LocalCurrency.current
    val shown = snapshot.transactions.filter {
        AreaScope.contains(snapshot.household(it.householdId), selected, currencyCode) && YearMonth.from(it.date) == month
    }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val result = withContext(Dispatchers.IO) { runCatching { TransactionCsv.parseResult(readBytes(context, uri)) } }
            result.onSuccess { importResult = it }.onFailure {
                failure = Texts.s(R.string.system_import_error_title) to (if (it is CsvImportException) it.message.orEmpty() else Texts.s(R.string.system_csv_unreadable))
            }
        }
    }

    fun export(pdf: Boolean) {
        vm.requirePro(Texts.s(if (pdf) R.string.system_feature_pdf_export else R.string.system_feature_csv_export)) {
            scope.launch {
                val result = withContext(Dispatchers.IO) {
                    runCatching {
                        val zone = ZoneId.systemDefault()
                        if (pdf) {
                            TransactionPdf.render(shown, monthTitle(month), zone, currencyCode) { snapshot.household(it)?.currency }
                        } else {
                            TransactionCsv.exportBytes(shown, snapshot, zone, currencyCode)
                        }
                    }
                }
                result.onSuccess {
                    runCatching {
                        shareFile(
                            context, TransactionCsv.fileName(month, if (pdf) "pdf" else "csv"), it,
                            if (pdf) "application/pdf" else "text/csv",
                        )
                    }.onFailure { failure = Texts.s(R.string.system_export_error_title) to Texts.s(R.string.system_export_failed) }
                }.onFailure { failure = Texts.s(R.string.system_export_error_title) to Texts.s(R.string.system_export_failed) }
            }
        }
    }

    Box {
        trigger { open = true }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            MenuAction(stringResource(R.string.system_menu_import_csv), "square.and.arrow.down") {
                open = false
                vm.requirePro(Texts.s(R.string.system_feature_csv_import)) { picker.launch(arrayOf("*/*")) }
            }
            MenuAction(stringResource(R.string.system_menu_export_csv), "tablecells") { open = false; export(pdf = false) }
            MenuAction(stringResource(R.string.system_menu_export_pdf), "doc.richtext") { open = false; export(pdf = true) }
        }
    }

    importResult?.let { parsed ->
        val duplicates = remember(parsed, snapshot) { TransactionCsv.likelyDuplicates(parsed.rows, snapshot.transactions) }
        val target = TransactionCsv.importFallback(snapshot, selected)
        // Zeilen in einer anderen Währung als ihr Bereich kommen nie hinein; es wird nicht umgerechnet.
        val otherCurrency = remember(parsed, snapshot, target, currencyCode) {
            TransactionCsv.rowsInOtherCurrency(parsed.rows, snapshot, target, currencyCode)
        }
        CsvImportPreview(
            rows = parsed.rows,
            skippedCount = parsed.skippedCount,
            duplicates = duplicates,
            otherCurrency = otherCurrency,
            fallbackCurrency = currencyCode,
            targets = { leftOut -> TransactionCsv.importTargets(parsed.rows, leftOut, snapshot, target) },
            onCancel = { importResult = null },
            onImport = { skipDuplicates ->
                val rows = parsed.rows.filterIndexed { index, _ -> index !in otherCurrency && !(skipDuplicates && index in duplicates) }
                val household = target
                if (household == null) {
                    importResult = null
                    failure = Texts.s(R.string.system_import_error_title) to Texts.s(R.string.system_import_no_area)
                } else {
                    val result = runCatching { vm.repo.importTransactions(TransactionCsv.drafts(rows, snapshot, household)) }
                    importResult = null
                    result.onFailure { failure = Texts.s(R.string.system_import_error_title) to Texts.s(R.string.system_import_save_failed) }
                }
            },
        )
    }
    failure?.let { (title, text) -> MessageDialog(title, text) { failure = null } }
}

// MARK: - CSV-Vorschau

@Composable
private fun CsvImportPreview(
    rows: List<CsvImportRow>,
    skippedCount: Int,
    duplicates: Set<Int>,
    otherCurrency: Set<Int>,
    fallbackCurrency: String,
    targets: (leftOut: Set<Int>) -> List<CsvImportTarget>,
    onCancel: () -> Unit,
    onImport: (skipDuplicates: Boolean) -> Unit,
) {
    val zone = ZoneId.systemDefault()
    var skipDuplicates by remember { mutableStateOf(true) }
    val left = if (skipDuplicates) duplicates + otherCurrency else otherCurrency
    val importCount = rows.size - left.size
    Dialog(onDismissRequest = onCancel, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SheetWindow()
        androidx.compose.material3.Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.fillMaxSize().statusBarsPadding()) {
                SheetHeader(
                    stringResource(R.string.system_import_title), onCancel, closeTitle = stringResource(R.string.system_cancel),
                    onConfirm = { onImport(skipDuplicates) }, confirmTitle = stringResource(R.string.system_import), confirmEnabled = importCount > 0,
                )
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(horizontal = 17.dp).padding(top = 18.dp, bottom = 44.dp),
                    verticalArrangement = Arrangement.spacedBy(26.dp),
                ) {
                    FormCard {
                        Column(Modifier.padding(17.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(
                                pluralStringResource(R.plurals.system_import_summary, importCount, importCount),
                                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                            if (duplicates.isNotEmpty()) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(
                                        pluralStringResource(R.plurals.system_import_skip_duplicates, duplicates.size, duplicates.size),
                                        Modifier.weight(1f),
                                    )
                                    Switch(checked = skipDuplicates, onCheckedChange = { skipDuplicates = it })
                                }
                                Text(
                                    stringResource(R.string.system_import_duplicates_hint),
                                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            if (otherCurrency.isNotEmpty()) {
                                ImportWarning(pluralStringResource(R.plurals.currencysum_import_other_currency, otherCurrency.size, otherCurrency.size))
                            }
                            if (skippedCount > 0) {
                                ImportWarning(pluralStringResource(R.plurals.system_import_skipped_rows, skippedCount, skippedCount))
                            }
                        }
                    }
                    val areas = targets(left)
                    if (areas.isNotEmpty()) {
                        FormSection(stringResource(R.string.system_import_target)) {
                            areas.forEachIndexed { index, area ->
                                ImportTargetRow(area)
                                if (index < areas.lastIndex) FormDivider()
                            }
                        }
                    }
                    FormSection(stringResource(R.string.system_import_preview)) {
                        val shown = rows.take(50)
                        shown.forEachIndexed { index, row ->
                            Row(
                                Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text(row.title, style = MaterialTheme.typography.titleMedium, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold, maxLines = 1)
                                    Text(day(row.date(zone)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                if (index in duplicates) {
                                    Icon(
                                        Icons2.of("doc.on.doc"), stringResource(R.string.transactions_possible_duplicate),
                                        Modifier.padding(end = 8.dp).size(18.dp), tint = DesignColor.warn,
                                    )
                                }
                                Text(
                                    CurrencyTotals.format(row.amount, row.currencyCode ?: fallbackCurrency),
                                    color = if (index in otherCurrency) MaterialTheme.colorScheme.onSurfaceVariant else androidx.compose.ui.graphics.Color.Unspecified,
                                )
                            }
                            if (index < shown.lastIndex) FormDivider()
                        }
                    }
                }
            }
        }
    }
}

/** Ein Zielbereich: Name, bei Bedarf „Archiviert“, rechts die Zahl der Buchungen. */
@Composable
private fun ImportTargetRow(area: CsvImportTarget) {
    Row(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(horizontal = 17.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(area.name)
            if (area.isArchived) {
                val tint = DesignColor.warn.readable()
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Icon(Icons2.of("archivebox"), null, Modifier.size(16.dp), tint = tint)
                    Text(stringResource(R.string.system_import_target_archived), style = DesignType.footnote, color = tint)
                }
            }
        }
        Text(NumberFormat.getIntegerInstance(Texts.locale).format(area.count), color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** Zeilen, die nicht mitkommen: orange mit Warnzeichen. */
@Composable
private fun ImportWarning(text: String) {
    val tint = DesignColor.warn.readable()
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons2.of("exclamationmark.triangle"), null, Modifier.size(18.dp), tint = tint)
        Text(text, style = DesignType.footnote, color = tint)
    }
}

// MARK: - Wiederkehrende Buchungen

/** Das erste Fälligkeitsdatum nach der letzten Buchung, das nicht in der Vergangenheit liegt. */
internal fun nextOccurrence(last: LocalDate, today: LocalDate): LocalDate {
    var months = 1L
    while (last.plusMonths(months) < today && months < 1200) months++
    return last.plusMonths(months)
}

@Composable
private fun RecurringTransactionsDialog(vm: AppViewModel, snapshot: Snapshot, selected: String?, onClose: () -> Unit) {
    val candidates = remember(snapshot, selected) {
        RecurringDetector.detect(
            snapshot.transactions.filter { selected == null || it.householdId == selected },
            existingFixedCosts = snapshot.fixedCosts.filter { selected == null || it.householdId == selected },
        )
    }
    var added by remember { mutableStateOf(setOf<String>()) }
    var failure by remember { mutableStateOf<String?>(null) }
    failure?.let { MessageDialog(stringResource(R.string.system_recurring_failed_title), it) { failure = null } }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SheetWindow()
        androidx.compose.material3.Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.fillMaxSize().statusBarsPadding()) {
                SheetHeader(stringResource(R.string.system_recurring_title), onClose, closeTitle = stringResource(R.string.system_close))
                if (candidates.isEmpty()) {
                    Column(Modifier.weight(1f).fillMaxWidth().padding(32.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(Icons.Filled.Autorenew, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(40.dp))
                        Gap(12)
                        Text(stringResource(R.string.system_recurring_none), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                        Gap(4)
                        Text(
                            stringResource(R.string.system_recurring_none_text),
                            color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium,
                            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                        )
                    }
                } else {
                    Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(horizontal = 17.dp).padding(top = 18.dp, bottom = 44.dp)) {
                        FormCard {
                            candidates.forEachIndexed { index, candidate ->
                                val done = candidate.title in added
                                Row(
                                    Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Icon(Icons.Filled.Autorenew, null, tint = MaterialTheme.colorScheme.primary)
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(candidate.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                        Text(
                                            pluralStringResource(R.plurals.system_recurring_count, candidate.occurrences, candidate.occurrences),
                                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                    Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text(money(candidate.amount), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                                        Text(
                                            stringResource(if (done) R.string.system_recurring_added else R.string.system_recurring_adopt),
                                            style = MaterialTheme.typography.labelMedium,
                                            color = if (done) MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f) else MaterialTheme.colorScheme.primary,
                                            modifier = Modifier.clickable(enabled = !done) {
                                                runCatching { addFixedCost(vm, candidate) }
                                                    .onSuccess { added = added + candidate.title }
                                                    .onFailure { failure = Texts.s(R.string.system_recurring_failed) }
                                            },
                                        )
                                    }
                                }
                                if (index < candidates.lastIndex) FormDivider()
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Übernimmt einen Vorschlag als monatliche Fixkosten, manuell gebucht, ab dem Folgemonat. */
private fun addFixedCost(vm: AppViewModel, candidate: RecurringCandidate) {
    val draft = RecurringDetector.makeFixedCost(candidate)
    vm.repo.saveFixedCost(
        existing = null,
        household = candidate.householdId,
        budgetId = candidate.budgetId,
        title = draft.title,
        amount = draft.amount,
        frequency = draft.frequency,
        schedule = draft.schedule,
        anchor = draft.anchor,
        automatic = draft.automatic,
        note = "",
        reminder = draft.reminder,
        dayOfMonth = draft.dayOfMonth,
    )
}

// MARK: - Daten übertragen (Einstellungen)

/** Die Zeilen des Abschnitts „Daten“: Sicherung (JSON, kompatibel mit der iPhone-App), Archive und Wiederkehrendes. */
@Composable
fun DataTransferSection(vm: AppViewModel, onArchive: (budgetsOnly: Boolean) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val service = remember { BackupService(vm.store, vm.receipts, vm.settings) }
    var pending by remember { mutableStateOf<BackupPlan?>(null) }
    var failure by remember { mutableStateOf<Pair<String, String>?>(null) }
    var showRecurring by remember { mutableStateOf(false) }
    val snapshot by vm.snapshot.collectAsState()
    val selected by vm.selectedHousehold.collectAsState()

    val saver = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val result = withContext(Dispatchers.IO) {
                runCatching {
                    // Belege, die nur auf dem Server liegen, kommen vorher aufs Gerät.
                    kotlinx.coroutines.runBlocking { vm.ensureReceiptsLocal() }
                    val data = service.export()
                    (context.contentResolver.openOutputStream(uri, "wt") ?: throw java.io.IOException(Texts.s(R.string.system_file_unwritable))).use { it.write(data) }
                }
            }
            result.onFailure { failure = Texts.s(R.string.system_backup_export) to Texts.s(R.string.system_backup_export_failed, it.message.orEmpty()) }
        }
    }
    val opener = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val result = withContext(Dispatchers.IO) { runCatching { service.check(readBytes(context, uri)) } }
            result.onSuccess { pending = it }.onFailure {
                failure = Texts.s(R.string.system_backup_import) to (if (it is BackupException) it.message.orEmpty() else Texts.s(R.string.system_backup_unreadable))
            }
        }
    }

    Column {
        SettingsRow("square.and.arrow.up", stringResource(R.string.system_backup_export)) { saver.launch(BackupCodec.DEFAULT_FILENAME) }
        FormDivider()
        SettingsRow("square.and.arrow.down", stringResource(R.string.system_backup_import)) { opener.launch(arrayOf("application/json", "text/plain", "application/octet-stream", "*/*")) }
        // Die Sicherung vor dem Zurücksetzen (Kontowechsel) bleibt auf dem Gerät und lässt sich hier noch einmal ablegen.
        val latest = remember { AccountSwitch.latestBackup(File(context.filesDir, "Sicherungen")) }
        if (latest != null) {
            FormDivider()
            SettingsRow("square.and.arrow.up", stringResource(R.string.system_backup_share_latest)) { shareBackup(context, latest) }
        }
        FormDivider()
        SettingsRow("archivebox", stringResource(R.string.shell_archived_budgets)) { onArchive(true) }
        FormDivider()
        SettingsRow("archivebox", stringResource(R.string.settings_archived_goals)) { onArchive(false) }
        FormDivider()
        SettingsRow("arrow.triangle.2.circlepath", stringResource(R.string.system_menu_recurring)) {
            vm.requirePro(Texts.s(R.string.system_feature_recurring)) { showRecurring = true }
        }
    }
    if (showRecurring) RecurringTransactionsDialog(vm, snapshot, selected) { showRecurring = false }

    pending?.let { plan ->
        AlertDialog(
            onDismissRequest = { pending = null },
            title = { Text(stringResource(R.string.system_backup_import_title)) },
            text = {
                Text(stringResource(R.string.system_backup_import_text))
            },
            confirmButton = {
                TextButton(onClick = {
                    pending = null
                    scope.launch {
                        val result = withContext(Dispatchers.IO) {
                            runCatching {
                                // Ein laufender Abgleich schreibt sonst mitten in die Wiederherstellung.
                                vm.syncLock.withLock {
                                    service.restore(plan)
                                    vm.repo.ensureDefaultHousehold()
                                    vm.settleAfterRestore()
                                }
                            }
                        }
                        vm.selectedHousehold.value = null
                        result.onFailure { failure = Texts.s(R.string.system_backup_import) to it.message.orEmpty() }
                    }
                }) { Text(stringResource(R.string.system_backup_replace), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { pending = null }) { Text(stringResource(R.string.system_cancel)) } },
        )
    }
    failure?.let { (title, text) -> MessageDialog(title, text) { failure = null } }
}

