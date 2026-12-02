package de.pasukistudio.elyrabudget.ui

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
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.data.Budget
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
            navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Zurück") } },
        )
    }) { padding -> Box(Modifier.padding(padding).fillMaxSize()) { content() } }
}

// MARK: - Archiv

@Composable
fun ArchiveScreen(snapshot: Snapshot, repo: Repository, onBack: () -> Unit) {
    val budgets = snapshot.budgets.filter { it.isArchived }
    val goals = snapshot.goals.filter { it.isArchived }
    val areas = snapshot.households.filter { it.isArchived }
    SubScreen("Archiv", onBack) {
        LazyColumn(Modifier.fillMaxSize()) {
            if (budgets.isEmpty() && goals.isEmpty() && areas.isEmpty()) {
                item { EmptyHint("Nichts archiviert.") }
            }
            if (budgets.isNotEmpty()) item {
                Section("Budgets") {
                    Column {
                        budgets.forEachIndexed { i, b ->
                            ArchiveRow(b.iconName, b.colorHex, b.name, snapshot.household(b.householdId)?.name,
                                onRestore = { repo.archiveBudget(b.id, false) }, onDelete = { repo.deleteBudget(b.id) })
                            if (i < budgets.lastIndex) Divider()
                        }
                    }
                }
            }
            if (goals.isNotEmpty()) item {
                Section("Sparziele") {
                    Column {
                        goals.forEachIndexed { i, g ->
                            ArchiveRow(g.iconName, g.colorHex, g.name, snapshot.household(g.householdId)?.name,
                                onRestore = { repo.archiveGoal(g.id, false) }, onDelete = { repo.deleteGoal(g.id) })
                            if (i < goals.lastIndex) Divider()
                        }
                    }
                }
            }
            if (areas.isNotEmpty()) item {
                Section("Bereiche") {
                    Column {
                        areas.forEachIndexed { i, a ->
                            ArchiveRow(a.iconName, a.colorHex, a.name, null, onRestore = { repo.archiveHousehold(a.id, false) }, onDelete = null)
                            if (i < areas.lastIndex) Divider()
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ArchiveRow(icon: String, color: String, title: String, subtitle: String?, onRestore: () -> Unit, onDelete: (() -> Unit)?) {
    var confirm by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            SquareBadge(icon, color)
            Column(Modifier.weight(1f)) {
                Text(title)
                if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            TextButton(onClick = onRestore) { Text("Wiederherstellen") }
            if (onDelete != null) TextButton(onClick = { confirm = true }) { Text("Löschen", color = Ios.red()) }
        }
    }
    if (confirm && onDelete != null) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text("„$title“ löschen?") },
            text = { Text("Das lässt sich nicht rückgängig machen.") },
            confirmButton = { TextButton(onClick = { confirm = false; onDelete() }) { Text("Löschen", color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text("Abbrechen") } },
        )
    }
}

// MARK: - Statistiken

@Composable
fun StatisticsScreen(vm: AppViewModel, snapshot: Snapshot, selected: String?, month: YearMonth, onMonth: (YearMonth) -> Unit, onBack: () -> Unit) {
    val pro by vm.isPro.collectAsState()
    SubScreen("Statistiken", onBack) {
        val content: @Composable () -> Unit = { StatisticsContent(snapshot, selected, month, onMonth) }
        if (pro) content() else ProTeaser(
            vm, "Statistiken mit Pro", "Sieh auf einen Blick, wohin dein Geld fließt.", "statistics", Modifier.fillMaxSize(),
        ) { content() }
    }
}

@Composable
private fun StatisticsContent(snapshot: Snapshot, selected: String?, month: YearMonth, onMonth: (YearMonth) -> Unit) {
    val households = snapshot.households.filter { !it.isArchived && (selected == null || it.id == selected) }
    val ids = households.map { it.id }.toSet()
    val inMonth = snapshot.transactions.filter { it.householdId in ids && YearMonth.from(it.date) == month }
    val spent = households.fold(BigDecimal.ZERO) { sum, h -> sum + snapshot.used(h.id, month) }
    val income = inMonth.filter { it.type == TransactionType.INCOME }.fold(BigDecimal.ZERO) { sum, t -> sum + t.amount.abs() }
    val days = if (month == YearMonth.now()) LocalDate.now().dayOfMonth else month.lengthOfMonth()
    val perDay = if (days > 0) spent.divide(BigDecimal(days), 2, RoundingMode.HALF_UP) else BigDecimal.ZERO
    val budgets = snapshot.budgets.filter { it.householdId in ids && !it.isArchived }
        .map { it to snapshot.budgetUsage(it.id, month) }.filter { it.second.signum() > 0 }.sortedByDescending { it.second }
    val rest = spent - budgets.fold(BigDecimal.ZERO) { sum, p -> sum + p.second }
    val slices = budgets.map { (b, u) -> Slice(b.name, u.toDouble(), hex(b.colorHex)) } +
        (if (rest.signum() > 0) listOf(Slice("Ohne Budget", rest.toDouble(), MaterialTheme.colorScheme.outline)) else emptyList())

    LazyColumn(Modifier.fillMaxSize()) {
        item { MonthSwitcher(month, onMonth) }
        item {
            Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Tile("Ausgaben", money(spent), Modifier.weight(1f))
                    Tile("Einnahmen", money(income), Modifier.weight(1f), Ios.green())
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Tile("Saldo", money(income - spent), Modifier.weight(1f), if (income >= spent) Ios.green() else Ios.red())
                    Tile("Ø pro Tag", money(perDay), Modifier.weight(1f))
                }
            }
        }
        item {
            Section("Ausgaben nach Budget") {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (slices.isEmpty()) {
                        EmptyHint("In diesem Monat gibt es noch keine Ausgaben.")
                    } else {
                        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { Donut(slices) }
                        val total = slices.sumOf { it.value }
                        for (slice in slices) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Box(Modifier.size(10.dp).clip(CircleShape).background(slice.color))
                                Text(slice.label, Modifier.weight(1f))
                                Text("${(slice.value / total * 100).toInt()} %", color = MaterialTheme.colorScheme.onSurfaceVariant)
                                Text(money(BigDecimal(slice.value).setScale(2, RoundingMode.HALF_UP)), fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }
            }
        }
        item { androidx.compose.foundation.layout.Spacer(Modifier.padding(32.dp)) }
    }
}

@Composable
private fun Tile(title: String, value: String, modifier: Modifier, color: androidx.compose.ui.graphics.Color = androidx.compose.ui.graphics.Color.Unspecified) {
    Card(modifier, padding = 14.dp) {
        Text(title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = color)
    }
}

// MARK: - Budget-Detail

@Composable
fun BudgetDetailScreen(
    snapshot: Snapshot, budget: Budget, month: YearMonth, onMonth: (YearMonth) -> Unit,
    onEdit: (Editor) -> Unit, onBack: () -> Unit,
) {
    val current = snapshot.budget(budget.id) ?: budget
    val usage = snapshot.budgetUsage(current.id, month)
    val progress = if (current.limit.signum() > 0) usage.toDouble() / current.limit.toDouble() else 0.0
    val household = snapshot.household(current.householdId)
    val tone = Ios.status(progress, (household?.greenThreshold ?: 70) / 100.0, (household?.orangeThreshold ?: 100) / 100.0)
    val rows = snapshot.transactions.filter { it.budgetId == current.id && YearMonth.from(it.date) == month }
    SubScreen(current.name, onBack) {
        LazyColumn(Modifier.fillMaxSize()) {
            item { MonthSwitcher(month, onMonth) }
            item {
                Card(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), radius = 24.dp, padding = 20.dp, onClick = { onEdit(Editor.BudgetItem(current, null)) }) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        SquareBadge(current.iconName, current.colorHex, 48)
                        Column(Modifier.weight(1f)) {
                            Text(money(usage), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                            if (current.limit.signum() > 0) {
                                val left = current.limit - usage
                                Text(
                                    if (left.signum() >= 0) "noch ${money(left)} von ${money(current.limit)}" else "${money(left.negate())} über ${money(current.limit)}",
                                    style = MaterialTheme.typography.bodySmall, color = if (left.signum() < 0) Ios.red() else MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    }
                    if (current.limit.signum() > 0) {
                        androidx.compose.foundation.layout.Spacer(Modifier.padding(top = 12.dp))
                        Bar(progress, tone, height = 8.dp)
                    }
                }
            }
            item {
                Section("Buchungen") {
                    Column {
                        if (rows.isEmpty()) EmptyHint("In diesem Monat gibt es hier noch keine Buchungen.")
                        rows.forEachIndexed { i, t ->
                            val sign = if (t.type == TransactionType.EXPENSE) "−" else "+"
                            ListRow(current.iconName, current.colorHex, t.title, day(t.date), sign + money(t.amount.abs())) { onEdit(Editor.Transaction(t, null)) }
                            if (i < rows.lastIndex) Divider()
                        }
                    }
                }
            }
            item {
                Row(Modifier.fillMaxWidth().padding(16.dp), horizontalArrangement = Arrangement.Center) {
                    TextButton(onClick = { onEdit(Editor.BudgetItem(current, null)) }) { Text("Bearbeiten") }
                }
            }
        }
    }
}

// MARK: - Sparziel-Detail

@Composable
fun GoalDetailScreen(vm: AppViewModel, snapshot: Snapshot, goalId: String, onEdit: (Editor) -> Unit, onBack: () -> Unit) {
    val goal = snapshot.goal(goalId)
    if (goal == null) { onBack(); return }
    val pro by vm.isPro.collectAsState()
    val forecast = de.pasukistudio.elyrabudget.notify.SavingsForecast.calculate(goal, LocalDate.now())
    val hasTarget = goal.targetAmount != null && goal.targetAmount.signum() > 0
    val contributions = goal.contributions.sortedByDescending { it.bookedAt }
    SubScreen(goal.name, onBack) {
        LazyColumn(Modifier.fillMaxSize()) {
            item {
                Card(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), radius = 24.dp, padding = 20.dp) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        if (hasTarget) Ring(goal.progress, hex(goal.colorHex), 72.dp, "${(goal.progress * 100).toInt()} %")
                        else SquareBadge(goal.iconName, goal.colorHex, 56)
                        Column(Modifier.weight(1f)) {
                            Text(money(goal.saved), style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
                            Text(
                                listOfNotNull(
                                    goal.targetAmount?.takeIf { hasTarget }?.let { "von ${money(it)}" },
                                    goal.targetDate?.let { "bis ${day(it)}" },
                                ).joinToString(" · ").ifEmpty { if (goal.isReserve) "Rücklage" else "Ohne Ziel" },
                                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    Row(Modifier.fillMaxWidth().padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        androidx.compose.material3.Button(onClick = { onEdit(Editor.Contribution(goal)) }, modifier = Modifier.weight(1f)) { Text("Einzahlen") }
                        androidx.compose.material3.OutlinedButton(onClick = { onEdit(Editor.Saving(goal, null)) }, modifier = Modifier.weight(1f)) { Text("Bearbeiten") }
                    }
                }
            }
            if (hasTarget) item {
                Section("Prognose") {
                    val content: @Composable () -> Unit = {
                        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            forecast.monthlyRate?.let { ValueRow("Sparrate pro Monat", money(it.setScale(2, RoundingMode.HALF_UP))) }
                            forecast.requiredMonthlyAmount?.takeIf { goal.targetDate != null }?.let { ValueRow("Nötig pro Monat", money(it.setScale(2, RoundingMode.HALF_UP))) }
                            forecast.estimatedCompletionDate?.let { ValueRow("Voraussichtlich erreicht", day(it)) }
                            forecast.isOnTrack?.let { ValueRow("Zieldatum", if (it) "Im Plan" else "Knapp", if (it) Ios.green() else Ios.orange()) }
                            forecast.explanation?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                        }
                    }
                    if (pro) content() else ProTeaser(vm, "Prognose mit Pro", "Sieh, wann du dein Ziel erreichst.", "forecast", Modifier.fillMaxWidth()) { content() }
                }
            }
            item {
                Section("Einzahlungen") {
                    Column {
                        if (contributions.isEmpty()) EmptyHint("Noch keine Einzahlungen.")
                        contributions.forEachIndexed { i, c ->
                            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(if (c.amount.signum() >= 0) "Einzahlung" else "Entnahme")
                                    Text(
                                        listOf(day(c.bookedAt.localDate()), c.note).filter { it.isNotBlank() }.joinToString(" · "),
                                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                                Text(money(c.amount), fontWeight = FontWeight.SemiBold)
                                if (!c.automatic) TextButton(onClick = { vm.repo.deleteContribution(c.id) }) { Text("Löschen", color = Ios.red()) }
                            }
                            if (i < contributions.lastIndex) Divider()
                        }
                    }
                }
            }
            item { androidx.compose.foundation.layout.Spacer(Modifier.padding(32.dp)) }
        }
    }
}
