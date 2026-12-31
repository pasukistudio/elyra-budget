package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import java.time.LocalDate
import java.time.YearMonth

// MARK: - Buchungen

private fun dayTitle(date: LocalDate): String = when (date) {
    LocalDate.now() -> Texts.s(R.string.shell_today)
    LocalDate.now().minusDays(1) -> Texts.s(R.string.shell_yesterday)
    else -> Texts.formatter(R.string.shell_fmt_weekday_date).format(date)
}

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun TransactionsScreen(
    snapshot: Snapshot, selected: String?, month: YearMonth, onMonth: (YearMonth) -> Unit, onEdit: (Editor) -> Unit,
    onDelete: (String) -> Unit = {},
) {
    var dayFilter by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<LocalDate?>(null) }
    var budgetFilter by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    var typeFilter by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<TransactionType?>(null) }
    var filtering by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<Tx?>(null) }
    val filterActive = dayFilter != null || budgetFilter != null || typeFilter != null
    var query by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf("") }
    val needle = fold(query.trim())
    val items = snapshot.transactions.filter { (selected == null || it.householdId == selected) && YearMonth.from(it.date) == month }
        .filter { dayFilter == null || it.date == dayFilter }
        .filter { when (budgetFilter) { null -> true; "none" -> it.budgetId == null; else -> it.budgetId == budgetFilter } }
        .filter { typeFilter == null || it.type == typeFilter }
        .filter { needle.isEmpty() || fold(it.title + " " + it.note + " " + snapshot.budget(it.budgetId)?.name.orEmpty()).contains(needle) }
    val groups = items.groupBy { it.date }.toSortedMap(compareByDescending<LocalDate> { it })
    var searching by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf(false) }
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    val showHousehold = selected == null && snapshot.households.size > 1
    val searchLabel = stringResource(R.string.shell_search_transactions)
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer.copy(alpha = 0.6f)).padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            if (searching) {
                androidx.compose.material3.OutlinedTextField(
                    query, { query = it }, singleLine = true, placeholder = { Text(stringResource(R.string.shell_search_transactions)) },
                    shape = androidx.compose.foundation.shape.RoundedCornerShape(10.dp),
                    modifier = Modifier.weight(1f),
                )
                IconButton(onClick = { query = ""; searching = false }) {
                    Icon(Icons.Filled.Clear, stringResource(R.string.shell_close_search), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            } else {
                val tone = androidx.compose.material3.ButtonDefaults.filledTonalButtonColors(
                    containerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.15f), contentColor = MaterialTheme.colorScheme.primary,
                )
                androidx.compose.material3.FilledTonalButton(onClick = { filtering = true }, colors = tone, modifier = Modifier.height(36.dp), contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp)) {
                    Icon(Icons.Filled.FilterList, null, modifier = Modifier.size(20.dp))
                    Text(stringResource(R.string.shell_filter_button), Modifier.padding(start = 6.dp), style = MaterialTheme.typography.labelLarge)
                }
                androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
                androidx.compose.material3.FilledTonalButton(onClick = { searching = true }, colors = tone, modifier = Modifier.height(36.dp).semantics { contentDescription = searchLabel }, contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp)) {
                    Icon(Icons.Filled.Search, null, modifier = Modifier.size(20.dp))
                }
            }
        }
        if (items.isEmpty()) {
            Column(Modifier.weight(1f).fillMaxWidth().padding(bottom = 88.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Icon(Icons2.of("list.bullet.rectangle"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f), modifier = Modifier.size(48.dp))
                val narrowed = needle.isNotEmpty() || filterActive
                Text(if (narrowed) stringResource(R.string.shell_no_matching_transactions) else stringResource(R.string.shell_no_transactions_yet), Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Text(if (narrowed) stringResource(R.string.shell_change_search) else stringResource(R.string.shell_transactions_appear_here), Modifier.padding(top = 4.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
            }
        } else LazyColumn(Modifier.weight(1f).fillMaxWidth()) {
            for ((date, rows) in groups) {
                item(key = "day-$date") {
                    Column(Modifier.padding(horizontal = 16.dp).padding(top = 18.dp)) {
                        Text(dayTitle(date), Modifier.padding(start = 16.dp, bottom = 10.dp), fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        androidx.compose.material3.Surface(shape = androidx.compose.foundation.shape.RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
                            Column {
                                rows.forEachIndexed { index, t -> androidx.compose.runtime.key(t.id) {
                                    val current by androidx.compose.runtime.rememberUpdatedState(t)
                                    val dismiss = androidx.compose.material3.rememberSwipeToDismissBoxState(
                                        confirmValueChange = { value ->
                                            if (value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart) deleting = current
                                            // Von links nach rechts: Bearbeiten (iOS zeigt beide Knöpfe am rechten Rand).
                                            if (value == androidx.compose.material3.SwipeToDismissBoxValue.StartToEnd) onEdit(Editor.Transaction(current, null))
                                            false
                                        },
                                    )
                                    androidx.compose.material3.SwipeToDismissBox(
                                        state = dismiss,
                                        backgroundContent = {
                                            val swiping = dismiss.dismissDirection != androidx.compose.material3.SwipeToDismissBoxValue.Settled
                                            val editing = dismiss.dismissDirection == androidx.compose.material3.SwipeToDismissBoxValue.StartToEnd
                                            Row(
                                                Modifier.fillMaxWidth().background(if (!swiping) Color.Transparent else if (editing) Ios.orange() else Ios.red()).padding(horizontal = 20.dp),
                                                horizontalArrangement = if (editing) Arrangement.Start else Arrangement.End, verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                if (swiping) Icon(if (editing) Icons.Filled.Edit else Icons.Filled.Delete, if (editing) stringResource(R.string.shell_edit) else stringResource(R.string.shell_delete), tint = Color.White)
                                            }
                                        },
                                    ) {
                                        Box(Modifier.background(MaterialTheme.colorScheme.surfaceContainer)) {
                                            TransactionRow(snapshot, t, showHousehold, onClick = { onEdit(Editor.Transaction(t, null)) }, onLongClick = { menuFor = t.id })
                                            androidx.compose.material3.DropdownMenu(expanded = menuFor == t.id, onDismissRequest = { menuFor = null }) {
                                                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { menuFor = null; onEdit(Editor.Transaction(t, null)) })
                                                androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menuFor = null; deleting = t })
                                            }
                                        }
                                    }
                                    if (index < rows.lastIndex) HorizontalDivider(Modifier.padding(start = 76.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                                } }
                            }
                        }
                    }
                }
            }
            item { androidx.compose.foundation.layout.Spacer(Modifier.padding(60.dp)) }
        }
    }
    deleting?.let { tx ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(stringResource(R.string.shell_delete_transaction_title)) },
            text = { Text(transactionDeletionText(tx.title, tx.hasReceipt, tx.hasLinkedContribution)) },
            confirmButton = { TextButton(onClick = { deleting = null; onDelete(tx.id) }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    if (filtering) {
        val budgets = snapshot.budgets.filter { !it.isArchived && (selected == null || it.householdId == selected) }.sortedBy { it.name.lowercase() }
        androidx.compose.material3.ModalBottomSheet(onDismissRequest = { filtering = false }, containerColor = MaterialTheme.colorScheme.background, sheetState = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
                Box(Modifier.fillMaxWidth().padding(bottom = 8.dp), contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.shell_filter_title), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    TextButton(onClick = { filtering = false }, modifier = Modifier.align(Alignment.CenterEnd)) { Text(stringResource(R.string.shell_done)) }
                }
                FilterSection(stringResource(R.string.shell_days)) {
                    FilterLine(stringResource(R.string.shell_all_days), "calendar", dayFilter == null) { dayFilter = null }
                    FormRow(stringResource(R.string.shell_select_day)) { DatePill(dayFilter ?: if (YearMonth.from(LocalDate.now()) == month) LocalDate.now() else month.atDay(1)) { dayFilter = it } }
                }
                FilterSection(stringResource(R.string.shell_budget)) {
                    FilterLine(stringResource(R.string.shell_all_budgets), "square.grid.2x2", budgetFilter == null) { budgetFilter = null }
                    FilterLine(stringResource(R.string.shell_no_budget), "tray", budgetFilter == "none") { budgetFilter = "none" }
                    for (b in budgets) FilterLine(b.name, b.iconName, budgetFilter == b.id) { budgetFilter = b.id }
                }
                FilterSection(stringResource(R.string.shell_transaction_type)) {
                    FilterLine(stringResource(R.string.shell_all_types), "arrow.up.arrow.down", typeFilter == null) { typeFilter = null }
                    for (type in TransactionType.entries) FilterLine(type.title, typeIcon(type), typeFilter == type) { typeFilter = type }
                }
                if (filterActive) {
                    androidx.compose.foundation.layout.Spacer(Modifier.padding(top = 16.dp))
                    androidx.compose.material3.Surface(shape = androidx.compose.foundation.shape.RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
                        Text(stringResource(R.string.shell_reset_filters), Modifier.clickable { dayFilter = null; budgetFilter = null; typeFilter = null }.padding(16.dp), color = Ios.red())
                    }
                }
            }
        }
    }
}

private fun typeIcon(type: TransactionType) = when (type) {
    TransactionType.EXPENSE -> "arrow.up.right"
    TransactionType.INCOME -> "arrow.down.left"
    TransactionType.REFUND -> "arrow.uturn.backward"
}

@Composable
private fun FilterSection(title: String, content: @Composable () -> Unit) {
    Text(title, Modifier.padding(start = 16.dp, top = 16.dp, bottom = 6.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    androidx.compose.material3.Surface(shape = androidx.compose.foundation.shape.RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
        Column { content() }
    }
}

@Composable
private fun FilterLine(title: String, icon: String, selected: Boolean, onClick: () -> Unit) {
    val tone = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons2.of(icon), null, tint = tone, modifier = Modifier.size(22.dp))
        Text(title, Modifier.weight(1f), color = tone)
        if (selected) Icon(Icons.Filled.Check, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
    }
}

/** Zeile einer Buchung wie in iOS: Symbol, Titel, Budget; rechts Betrag und Datum. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun TransactionRow(snapshot: Snapshot, t: Tx, showHousehold: Boolean, onClick: () -> Unit, onLongClick: () -> Unit) {
    val budget = snapshot.budget(t.budgetId)
    val tone = when (t.type) {
        TransactionType.EXPENSE -> Ios.red()
        TransactionType.INCOME -> Ios.green()
        TransactionType.REFUND -> if (LocalDark.current) Color(0xFF0A84FF) else Color(0xFF007AFF)
    }
    val accent = budget?.let { hex(it.colorHex) } ?: tone
    Row(
        Modifier.fillMaxWidth().combinedClickable(onLongClick = onLongClick, onClick = onClick).padding(horizontal = 16.dp, vertical = 18.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(Modifier.size(44.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(11.dp)).background(accent.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
            Icon(Icons2.of(budget?.iconName ?: typeIcon(t.type)), null, tint = accent, modifier = Modifier.size(20.dp))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(t.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
            if (t.hasReceipt) Text(stringResource(R.string.shell_receipt), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            t.roundUpOriginal?.let { original ->
                Text(roundUpLine(original, t.amount, ::money), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
            }
            if (budget != null) Text(budget.name, style = MaterialTheme.typography.bodySmall, color = accent, maxLines = 1)
            if (showHousehold) snapshot.householdName(t.householdId).let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1) }
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(money(t.signed), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = tone)
            Text(day(t.date), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
