package de.pasukistudio.elyrabudget.ui

import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts

import androidx.compose.foundation.combinedClickable
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Archive
import androidx.compose.foundation.layout.Spacer
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.background
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.filled.PictureAsPdf
import androidx.compose.ui.unit.sp
import de.pasukistudio.elyrabudget.data.TransactionCsv
import de.pasukistudio.elyrabudget.data.TransactionPdf
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.ui.graphics.Color
import de.pasukistudio.elyrabudget.data.Tx
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.data.AnalyticsSummary
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.BudgetMonthFigures
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.localDate
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.LocalDate
import java.time.YearMonth

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SubScreen(title: String, onBack: () -> Unit, content: @Composable () -> Unit) {
    BackHandler(onBack = onBack)
    Scaffold(topBar = {
        TopAppBar(
            title = { Text(title) },
            navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.shell_back)) } },
        )
    }) { padding -> Box(Modifier.padding(padding).fillMaxSize()) { content() } }
}

// MARK: - Archiv

@Composable
fun ArchiveScreen(snapshot: Snapshot, repo: Repository, onBack: () -> Unit, budgetsOnly: Boolean = false) {
    BackHandler(onBack = onBack)
    val budgets = snapshot.budgets.filter { it.isArchived }.sortedBy { it.name.lowercase() }
    val goals = if (budgetsOnly) emptyList() else snapshot.goals.filter { it.isArchived }
    val areas = if (budgetsOnly) emptyList() else snapshot.households.filter { it.isArchived }
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Spacer(Modifier.weight(1f))
            Text(if (budgetsOnly) stringResource(R.string.shell_archived_budgets) else stringResource(R.string.shell_archive), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Box(Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
                Text(stringResource(R.string.shell_done), color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.SemiBold, modifier = Modifier.clickable(onClick = onBack).padding(8.dp))
            }
        }
        if (budgets.isEmpty() && goals.isEmpty() && areas.isEmpty()) {
            Column(Modifier.fillMaxSize().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Icon(Icons.Filled.Archive, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(48.dp))
                Spacer(Modifier.height(12.dp))
                Text(if (budgetsOnly) stringResource(R.string.shell_no_archived_budgets) else stringResource(R.string.shell_archive_empty), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                run {
                    Spacer(Modifier.height(6.dp))
                    Text(if (budgetsOnly) stringResource(R.string.shell_archived_budgets_hint) else stringResource(R.string.shell_archive_hint), textAlign = androidx.compose.ui.text.style.TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        } else LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            if (budgets.isNotEmpty()) item {
                ArchiveGroup(if (budgetsOnly) null else stringResource(R.string.shell_budgets)) {
                    budgets.forEachIndexed { i, b ->
                        ArchiveRow(b.iconName, b.colorHex, b.name, if (b.limit.signum() > 0) money(b.limit) else stringResource(R.string.shell_no_limit),
                            stringResource(R.string.shell_delete_budget_permanently_title), stringResource(R.string.shell_budget_deleted_note, b.name),
                            onRestore = { repo.archiveBudget(b.id, false) }, onDelete = { repo.deleteBudget(b.id) })
                        if (i < budgets.lastIndex) FormDivider()
                    }
                }
            }
            if (goals.isNotEmpty()) item {
                ArchiveGroup(stringResource(R.string.shell_goals)) {
                    goals.forEachIndexed { i, g ->
                        ArchiveRow(g.iconName, g.colorHex, g.name, snapshot.household(g.householdId)?.name,
                            stringResource(R.string.shell_delete_archived_title), goalDeletionText(g.name, g.isReserve),
                            onRestore = { repo.archiveGoal(g.id, false) }, onDelete = { repo.deleteGoal(g.id) })
                        if (i < goals.lastIndex) FormDivider()
                    }
                }
            }
            if (areas.isNotEmpty()) item {
                ArchiveGroup(stringResource(R.string.shell_areas)) {
                    areas.forEachIndexed { i, a ->
                        ArchiveRow(a.iconName, a.colorHex, a.name, null, "", "", onRestore = { repo.archiveHousehold(a.id, false) }, onDelete = null)
                        if (i < areas.lastIndex) FormDivider()
                    }
                }
            }
        }
    }
}

@Composable
private fun ArchiveGroup(title: String?, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (title != null) Text(title, Modifier.padding(horizontal = 4.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        FormCard { content() }
    }
}

@Composable
private fun ArchiveRow(icon: String, color: String, title: String, subtitle: String?, confirmTitle: String, confirmText: String, onRestore: () -> Unit, onDelete: (() -> Unit)?) {
    var menu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    var confirm by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    Box {
        Row(
            Modifier.fillMaxWidth().clickable { menu = true }.padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SquareBadge(icon, color, 40)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Icon(Icons.Filled.Archive, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(16.dp))
        }
        androidx.compose.material3.DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_restore)) }, leadingIcon = { Icon(Icons2.of("arrow.uturn.backward"), null) }, onClick = { menu = false; onRestore() })
            if (onDelete != null) androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete_permanently), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menu = false; confirm = true })
        }
    }
    if (confirm && onDelete != null) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(confirmTitle) },
            text = { Text(confirmText) },
            confirmButton = { TextButton(onClick = { confirm = false; onDelete() }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
}

// MARK: - Statistiken

@Composable
fun StatisticsScreen(vm: AppViewModel, snapshot: Snapshot, selected: String?, month: YearMonth, onBack: () -> Unit) {
    val pro by vm.isPro.collectAsState()
    SubScreen(stringResource(R.string.shell_statistics), onBack) {
        val content: @Composable () -> Unit = { StatisticsContent(vm, snapshot, selected, month) }
        if (pro) content() else ProTeaser(
            vm, StatisticsTexts.TEASER_TITLE, StatisticsTexts.TEASER_MESSAGE, StatisticsTexts.TEASER_FEATURE, Modifier.fillMaxSize(),
        ) { content() }
    }
}

@Composable
private fun StatisticsContent(vm: AppViewModel, snapshot: Snapshot, selected: String?, month: YearMonth) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val currency = LocalCurrency.current
    var failure by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    val households = snapshot.households.filter { !it.isArchived && AreaScope.contains(it, selected, currency) }
    val ids = households.map { it.id }.toSet()
    val inMonth = snapshot.transactions.filter { it.householdId in ids && YearMonth.from(it.date) == month }
    val summary = AnalyticsSummary.of(snapshot, inMonth)
    val roundedUp = RoundUpSavings.of(snapshot.transactions, month, selected)
    val largest = summary.categories.maxOfOrNull { it.amount.toDouble() } ?: 0.0

    Column(Modifier.fillMaxSize().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
        Text(monthTitle(month), fontSize = 20.sp, fontWeight = FontWeight.Bold)
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Tile(stringResource(R.string.shell_expenses), money(summary.spent), Modifier.weight(1f), Ios.red())
                Tile(stringResource(R.string.shell_income), money(summary.income), Modifier.weight(1f), Ios.green())
            }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Tile(stringResource(R.string.shell_refunds), money(summary.refunds), Modifier.weight(1f), androidx.compose.ui.graphics.Color(0xFF30B0C7))
                Tile(stringResource(R.string.shell_transactions), inMonth.size.toString(), Modifier.weight(1f), Ios.orange())
            }
            if (roundedUp.hasRoundedUp) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Tile(
                        StatisticsTexts.ROUND_UP_TITLE, money(roundedUp.month), Modifier.weight(1f),
                        androidx.compose.ui.graphics.Color(0xFF00C7BE),
                        detail = StatisticsTexts.roundUpSince(money(roundedUp.total)),
                    )
                    androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
                }
            }
        }
        Text(StatisticsTexts.footnote(roundedUp.hasRoundedUp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (summary.categories.isNotEmpty()) {
            androidx.compose.foundation.layout.Column(
                Modifier.fillMaxWidth().clip(androidx.compose.foundation.shape.RoundedCornerShape(22.dp)).background(MaterialTheme.colorScheme.surfaceContainer).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(stringResource(R.string.shell_expenses_by_budget), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                for (category in summary.categories) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(category.name, Modifier.weight(1f), maxLines = 1)
                            Text(money(category.amount), fontWeight = FontWeight.SemiBold)
                        }
                        Box(Modifier.fillMaxWidth().height(14.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(4.dp)).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.06f))) {
                            Box(
                                Modifier.fillMaxWidth(barFraction(category.amount.toDouble(), largest)).height(14.dp)
                                    .clip(androidx.compose.foundation.shape.RoundedCornerShape(4.dp)).background(MaterialTheme.colorScheme.primary),
                            )
                        }
                    }
                }
            }
        }
        androidx.compose.material3.Button(
            onClick = {
                scope.launch {
                    val result = withContext(Dispatchers.IO) {
                        runCatching { TransactionPdf.render(inMonth, monthTitle(month), java.time.ZoneId.systemDefault(), currency) { snapshot.household(it)?.currency } }
                    }
                    result.onSuccess { bytes ->
                        runCatching { shareFile(context, TransactionCsv.fileName(month, "pdf"), bytes, "application/pdf") }
                            .onFailure { failure = StatisticsTexts.REPORT_ERROR }
                    }.onFailure { failure = StatisticsTexts.REPORT_ERROR }
                }
            },
            modifier = Modifier.fillMaxWidth(),
        ) {
            Icon(Icons.Filled.PictureAsPdf, null, Modifier.size(18.dp))
            Text("  ${StatisticsTexts.REPORT_BUTTON}")
        }
        androidx.compose.foundation.layout.Spacer(Modifier.height(24.dp))
    }
    failure?.let { message ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { failure = null }, title = { Text(StatisticsTexts.REPORT_ERROR_TITLE) }, text = { Text(message) },
            confirmButton = { TextButton(onClick = { failure = null }) { Text(stringResource(R.string.shell_ok)) } },
        )
    }
}

/** Kachel mit der Farbe der Kennzahl als zartem Hintergrund (`AnalyticsMetric`). */
@Composable
private fun Tile(title: String, value: String, modifier: Modifier, tint: androidx.compose.ui.graphics.Color, detail: String? = null) {
    Column(
        modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(18.dp)).background(tint.copy(alpha = 0.12f)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Text(title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
        if (detail != null) Text(detail, fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

// MARK: - Budget-Detail

@Composable
fun BudgetDetailScreen(
    snapshot: Snapshot, budget: Budget, month: YearMonth, onMonth: (YearMonth) -> Unit,
    onEdit: (Editor) -> Unit, onBack: () -> Unit, onDelete: (String) -> Unit = {},
) {
    androidx.activity.compose.BackHandler(onBack = onBack)
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<Tx?>(null) }
    val current = snapshot.budget(budget.id) ?: budget
    val accent = hex(current.colorHex)
    val rows = snapshot.transactions.filter { it.budgetId == current.id && YearMonth.from(it.date) == month }
        .sortedWith(compareByDescending<Tx> { it.date }.thenByDescending { it.bookedAt })
    deleting?.let { tx ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(stringResource(R.string.shell_delete_transaction_title)) },
            text = { Text(transactionDeletionText(tx.title, tx.hasReceipt, tx.hasLinkedContribution)) },
            confirmButton = { androidx.compose.material3.TextButton(onClick = { deleting = null; onDelete(tx.id) }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { androidx.compose.material3.TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    val figures = BudgetMonthFigures.of(current, rows)
    val expense = figures.countedExpenses
    val refund = figures.refunds
    val occupied = figures.occupied
    val remaining = current.limit - occupied
    val progress = if (current.limit.signum() > 0) (occupied.toDouble() / current.limit.toDouble()).coerceIn(0.0, 1.0) else 0.0
    fun newTransaction() = onEdit(Editor.Transaction(null, current.householdId, current.id))
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
                Box(Modifier.align(Alignment.CenterStart)) {
                    RoundBarButton(stringResource(R.string.shell_back), onBack) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, null, tint = MaterialTheme.colorScheme.primary) }
                }
                MonthControl(month, onMonth)
                Box(Modifier.align(Alignment.CenterEnd)) {
                    RoundBarButton(stringResource(R.string.shell_new_transaction), { newTransaction() }) { PlusIcon() }
                }
            }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(start = 17.dp, end = 17.dp, top = 14.dp, bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
                item {
                    FormCard {
                        Column(Modifier.padding(horizontal = 17.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(15.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Box(Modifier.size(44.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(12.dp)).background(accent.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
                                    Icon(Icons2.of(current.iconName), null, tint = accent, modifier = Modifier.size(20.dp))
                                }
                                Column(Modifier.weight(1f)) {
                                    Text(current.name, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, maxLines = 1)
                                    Text(stringResource(R.string.shell_budget_overview), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                androidx.compose.material3.FilledTonalButton(
                                    onClick = { onEdit(Editor.BudgetItem(current, null)) },
                                    colors = androidx.compose.material3.ButtonDefaults.filledTonalButtonColors(containerColor = accent.copy(alpha = 0.15f), contentColor = accent),
                                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 12.dp), modifier = Modifier.height(32.dp),
                                ) {
                                    Icon(Icons.Filled.Edit, null, modifier = Modifier.size(12.dp))
                                    Text(stringResource(R.string.shell_edit), Modifier.padding(start = 4.dp), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
                                }
                            }
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                SummaryValue(OverviewTexts.BUDGET_EXPENSES, money(expense), Alignment.Start, Color.Unspecified)
                                SummaryValue(stringResource(R.string.shell_refunds), money(refund), Alignment.End, if (refund.signum() > 0) Ios.green() else Color.Unspecified)
                            }
                            if (figures.notCounted.signum() > 0) {
                                Text(stringResource(R.string.shell_not_counted, money(figures.notCounted)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                SummaryValue(stringResource(R.string.shell_total_used), money(occupied), Alignment.Start, if (occupied.signum() < 0) Ios.green() else Color.Unspecified, prominent = true)
                                if (current.limit.signum() > 0) SummaryValue(stringResource(R.string.shell_remaining), money(remaining), Alignment.End, if (remaining.signum() < 0) Ios.red() else accent, prominent = true)
                            }
                            if (current.limit.signum() > 0) {
                                Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                                    Bar(progress, if (remaining.signum() < 0) Ios.red() else accent, height = 4.dp)
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                        Text(stringResource(R.string.shell_limit), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                        Text(money(current.limit), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                    }
                }
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(OverviewTexts.BUDGET_BOOKINGS, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Icon(Icons.Filled.Add, stringResource(R.string.shell_add_transaction), tint = accent, modifier = Modifier.size(24.dp).clickable { newTransaction() })
                        }
                        FormCard {
                            if (rows.isEmpty()) Text(OverviewTexts.BUDGET_NO_BOOKINGS, Modifier.padding(horizontal = 17.dp, vertical = 20.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            rows.forEachIndexed { i, t ->
                                val tone = when (t.type) {
                                    TransactionType.EXPENSE -> Color.Unspecified
                                    TransactionType.INCOME -> Ios.green()
                                    TransactionType.REFUND -> if (LocalDark.current) Color(0xFF0A84FF) else Color(0xFF007AFF)
                                }
                                Box {
                                Row(
                                    Modifier.fillMaxWidth().heightIn(min = 76.dp)
                                        .combinedClickable(onLongClick = { menuFor = t.id }, onClick = { onEdit(Editor.Transaction(t, null)) })
                                        .padding(horizontal = 17.dp),
                                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(13.dp),
                                ) {
                                    Box(Modifier.size(46.dp).clip(androidx.compose.foundation.shape.CircleShape).background(accent.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
                                        Icon(Icons2.of(current.iconName), null, tint = accent, modifier = Modifier.size(20.dp))
                                    }
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(t.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                        Text(t.type.title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                                    }
                                    Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(money(t.signed), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = tone, maxLines = 1)
                                        Text(Texts.formatter(R.string.shell_fmt_date_long_year).format(t.date), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                                androidx.compose.material3.DropdownMenu(expanded = menuFor == t.id, onDismissRequest = { menuFor = null }) {
                                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { menuFor = null; onEdit(Editor.Transaction(t, null)) })
                                    androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_delete), color = Ios.red()) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Ios.red()) }, onClick = { menuFor = null; deleting = t })
                                }
                                }
                                if (i < rows.lastIndex) HorizontalDivider(Modifier.padding(start = 72.dp, end = 17.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SummaryValue(title: String, value: String, align: Alignment.Horizontal, color: Color, prominent: Boolean = false) {
    Column(horizontalAlignment = align, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
        Text(value, style = if (prominent) MaterialTheme.typography.titleLarge else MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = color, maxLines = 1)
    }
}

// MARK: - Sparziel-Detail

@Composable
fun GoalDetailScreen(vm: AppViewModel, snapshot: Snapshot, goalId: String, onEdit: (Editor) -> Unit, onBack: () -> Unit) {
    val goal = snapshot.goal(goalId)
    if (goal == null) { onBack(); return }
    BackHandler(onBack = onBack)
    val pro by vm.isPro.collectAsState()
    val forecast = de.pasukistudio.elyrabudget.notify.SavingsForecast.calculate(goal, LocalDate.now(), bookedOccurrences = de.pasukistudio.elyrabudget.notify.SavingsForecast.bookedOccurrences(goal.id, snapshot.transactions))
    val hasTarget = goal.targetAmount != null && goal.targetAmount.signum() > 0
    val contributions = goal.contributions.sortedByDescending { it.bookedAt }
    var menu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
            BarPill(stringResource(R.string.shell_close), true, onBack, Modifier.align(Alignment.CenterStart))
            Text(goal.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
            Box(Modifier.align(Alignment.CenterEnd)) {
                RoundBarButton(stringResource(R.string.shell_more), { menu = true }) { Icon(Icons.Filled.MoreHoriz, null, tint = MaterialTheme.colorScheme.primary) }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.shell_deposit)) }, onClick = { menu = false; onEdit(Editor.Contribution(goal)) })
                    DropdownMenuItem(text = { Text(stringResource(R.string.shell_record_withdrawal)) }, onClick = { menu = false; onEdit(Editor.Contribution(goal, withdrawal = true)) })
                    DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit)) }, onClick = { menu = false; onEdit(Editor.Saving(goal, null)) })
                }
            }
        }
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(horizontal = 17.dp).padding(top = 18.dp, bottom = 44.dp),
            verticalArrangement = Arrangement.spacedBy(26.dp),
        ) {
            FormSection(stringResource(R.string.shell_overview)) {
                FormRow(stringResource(R.string.shell_saved)) { Text(money(goal.saved), color = grey) }
                if (hasTarget) {
                    val target = goal.targetAmount!!
                    FormDivider()
                    FormRow(stringResource(R.string.shell_target_amount)) { Text(money(target), color = grey) }
                    if (goal.targetDate != null) {
                        FormDivider()
                        FormRow(stringResource(R.string.shell_target_date)) { Text(day(goal.targetDate), color = grey) }
                    }
                    FormDivider()
                    FormRow(stringResource(R.string.shell_remaining)) { Text(money((target - goal.saved).max(java.math.BigDecimal.ZERO)), color = grey) }
                    FormDivider()
                    androidx.compose.material3.LinearProgressIndicator(
                        progress = { goal.progress.toFloat().coerceIn(0f, 1f) },
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 18.dp),
                        color = if (goal.progress >= 1) Ios.green() else MaterialTheme.colorScheme.primary,
                        drawStopIndicator = {},
                    )
                } else {
                    FormDivider()
                    Text(stringResource(R.string.shell_free_reserve_no_target), Modifier.padding(17.dp), color = grey)
                }
            }
            FormSection(stringResource(R.string.shell_forecast)) {
                val content: @Composable () -> Unit = {
                    Column {
                        forecast.monthlyRate?.let { FormRow(stringResource(R.string.shell_monthly_savings)) { Text(money(it.setScale(2, RoundingMode.HALF_UP)), color = grey) } }
                        forecast.requiredMonthlyAmount?.takeIf { it.signum() > 0 }?.let { FormDivider(); FormRow(stringResource(R.string.shell_needed_by_target)) { Text(money(it.setScale(2, RoundingMode.HALF_UP)), color = grey) } }
                        forecast.estimatedCompletionDate?.let { FormDivider(); FormRow(stringResource(R.string.shell_expected_completion)) { Text(monthTitle(YearMonth.from(it)), color = grey) } }
                        forecast.explanation?.let {
                            Text(it, Modifier.padding(17.dp), style = MaterialTheme.typography.bodySmall, color = if (forecast.isOnTrack == false) Ios.orange() else grey)
                        }
                    }
                }
                if (pro) content() else ProTeaser(vm, stringResource(R.string.shell_when_reach_goal), stringResource(R.string.shell_pro_calculates), StatisticsTexts.FORECAST_FEATURE, Modifier.fillMaxWidth()) { content() }
            }
            FormSection(stringResource(R.string.shell_history)) {
                if (contributions.isEmpty()) {
                    Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(stringResource(R.string.shell_no_deposits_yet), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                        Text(firstContributionText(goal.isReserve), color = grey, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                    }
                }
                contributions.forEachIndexed { i, c ->
                    Row(Modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(day(c.bookedAt.localDate()), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                            Text(
                                if (c.amount.signum() >= 0) (if (c.automatic) stringResource(R.string.shell_automatic_deposit) else stringResource(R.string.shell_manual_deposit)) else stringResource(R.string.shell_withdrawal),
                                style = MaterialTheme.typography.bodySmall, color = grey,
                            )
                            if (c.note.isNotBlank()) Text(c.note, style = MaterialTheme.typography.bodySmall, color = grey)
                        }
                        Text(money(c.amount), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    }
                    if (i < contributions.lastIndex) FormDivider()
                }
            }
        }
    }
}
