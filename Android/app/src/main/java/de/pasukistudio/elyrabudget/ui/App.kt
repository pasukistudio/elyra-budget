package de.pasukistudio.elyrabudget.ui

import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EventRepeat
import androidx.compose.material.icons.filled.NorthEast
import androidx.compose.material.icons.filled.Payments
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SwapVert
import androidx.compose.material.icons.filled.Timeline
import androidx.compose.material.icons.filled.TrackChanges
import androidx.compose.material.icons.filled.Tune
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.ui.unit.dp
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Autorenew
import androidx.compose.material.icons.filled.CloudDone
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.Dashboard
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.PieChart
import androidx.compose.material.icons.filled.Receipt
import androidx.compose.material.icons.filled.Savings
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.ui.graphics.vector.ImageVector
import de.pasukistudio.elyrabudget.AppViewModel

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ElyraApp(vm: AppViewModel) {
    val snapshot by vm.snapshot.collectAsState()
    val selected by vm.selectedHousehold.collectAsState()
    val month by vm.month.collectAsState()
    val session by vm.session.collectAsState()
    val status by vm.status.collectAsState()
    var tab by rememberSaveable { mutableStateOf(0) }
    var showAccount by rememberSaveable { mutableStateOf(false) }
    var editor by remember { mutableStateOf<Editor?>(null) }
    var showAreas by rememberSaveable { mutableStateOf(false) }
    var pickerOpen by remember { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }
    var sub by remember { mutableStateOf<String?>(null) }
    val snackbar = remember { SnackbarHostState() }

    // Ein Bereich, der verschwunden ist, darf nicht ausgewählt bleiben.
    LaunchedEffect(snapshot.households, selected) {
        if (selected != null && snapshot.household(selected) == null) vm.selectedHousehold.value = null
    }
    AccountSwitchDialog(vm)
    LaunchedEffect(session) { if (session != null) showAccount = false }

    androidx.activity.compose.BackHandler(enabled = showAccount && sub == null) { showAccount = false }
    var onboarding by remember { mutableStateOf(!vm.settings.onboardingDone && vm.repo.isFresh()) }
    var whatsNew by remember { mutableStateOf(vm.settings.onboardingDone && vm.settings.whatsNewSeen != de.pasukistudio.elyrabudget.BuildConfigInfo.VERSION) }
    LaunchedEffect(Unit) { if (!vm.settings.onboardingDone && !vm.repo.isFresh()) { vm.settings.onboardingDone = true; vm.settings.whatsNewSeen = de.pasukistudio.elyrabudget.BuildConfigInfo.VERSION } }
    // Zum Monatsanfang: Ist für den Bereich noch kein Budget festgelegt, fragt die App einmal danach (wie iOS).
    LaunchedEffect(snapshot.households, selected, onboarding, whatsNew) {
        if (onboarding || whatsNew || editor != null) return@LaunchedEffect
        val area = snapshot.household(selected) ?: snapshot.households.firstOrNull { !it.isArchived } ?: return@LaunchedEffect
        val thisMonth = java.time.YearMonth.now()
        val key = MonthlyBudgetPrompt.key(area.id, thisMonth)
        if (MonthlyBudgetPrompt.isDue(area, thisMonth, snapshot.allocations[area.id to thisMonth], vm.settings.monthlyPromptShown(key))) {
            vm.settings.markMonthlyPrompt(key)
            editor = Editor.MonthlyBudget(area, thisMonth)
        }
    }
    if (onboarding) { OnboardingScreen(vm) { onboarding = false }; return }
    val context = androidx.compose.ui.platform.LocalContext.current
    val transactionCount = snapshot.transactions.size
    LaunchedEffect(Unit) {
        val settings = vm.settings
        val now = System.currentTimeMillis()
        if (!de.pasukistudio.elyrabudget.review.ReviewPrompt.shouldAsk(settings.launchCount, transactionCount, settings.reviewFirstSeen, settings.reviewLastAsked, now)) return@LaunchedEffect
        kotlinx.coroutines.delay(2000)
        // Nie über einer anderen Frage.
        if (onboarding || whatsNew) return@LaunchedEffect
        val activity = context as? android.app.Activity ?: return@LaunchedEffect
        settings.reviewLastAsked = System.currentTimeMillis()
        val manager = com.google.android.play.core.review.ReviewManagerFactory.create(context)
        manager.requestReviewFlow().addOnSuccessListener { info -> manager.launchReviewFlow(activity, info) }
    }
    if (whatsNew) WhatsNewSheet { whatsNew = false; vm.settings.whatsNewSeen = de.pasukistudio.elyrabudget.BuildConfigInfo.VERSION }
    val subId = sub
    if (subId != null) {
        val openBudget = snapshot.budget(subId.removePrefix("budget:")).takeIf { subId.startsWith("budget:") }
        when {
            subId == "stats" -> StatisticsScreen(vm, snapshot, selected, month) { sub = null }
            subId == "archive" || subId == "archive-budgets" -> ArchiveScreen(snapshot, vm.repo, { sub = null }, budgetsOnly = subId == "archive-budgets")
            subId.startsWith("goal:") -> GoalDetailScreen(vm, snapshot, subId.removePrefix("goal:"), { editor = it }, { sub = null })
            openBudget != null -> BudgetDetailScreen(snapshot, openBudget, month, { vm.month.value = it }, { editor = it }, { sub = null }, onDelete = { vm.deleteTransaction(it) })
            else -> sub = null
        }
    } else if (showAccount) {
        AccountScreen(vm, onBack = { showAccount = false }, onEdit = { editor = it })
    } else {
        var budgetSort by remember { mutableStateOf(false) }
        var goalSort by remember { mutableStateOf(false) }
        val activeAreas = snapshot.households.filter { !it.isArchived }
        // Wie in der iOS-App ist immer ein Bereich gewählt.
        LaunchedEffect(activeAreas.map { it.id }, selected) {
            if (selected == null) activeAreas.firstOrNull()?.let { vm.selectedHousehold.value = it.id }
        }
        val current = snapshot.household(selected)
        Box(Modifier.fillMaxSize().background(androidx.compose.material3.MaterialTheme.colorScheme.background)) {
            Column(Modifier.fillMaxSize()) {
                // Kopfleiste: Bereichsmenü links, Monat in der Mitte, Aktionen rechts.
                Row(
                    Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp),
                    verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
                    horizontalArrangement = androidx.compose.foundation.layout.Arrangement.SpaceBetween,
                ) {
                    Box {
                        RoundBarButton(current?.name ?: stringResource(R.string.shell_select_area), { pickerOpen = true }) {
                            Icon(
                                Icons2.of(current?.iconName ?: "person.2.fill"), null,
                                tint = current?.let { hex(it.colorHex) } ?: androidx.compose.material3.MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        DropdownMenu(expanded = pickerOpen, onDismissRequest = { pickerOpen = false }) {
                            for (household in activeAreas) {
                                DropdownMenuItem(
                                    text = { Text(household.name) },
                                    leadingIcon = {
                                        Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                                            Icon(Icons.Filled.Check, null, Modifier.size(18.dp), tint = if (household.id == selected) androidx.compose.material3.MaterialTheme.colorScheme.onSurface else androidx.compose.ui.graphics.Color.Transparent)
                                            Spacer(Modifier.width(8.dp))
                                            Icon(Icons2.of(household.iconName), null, tint = hex(household.colorHex))
                                        }
                                    },
                                    onClick = { vm.selectedHousehold.value = household.id; pickerOpen = false },
                                )
                            }
                            androidx.compose.material3.HorizontalDivider()
                            current?.let { area ->
                                DropdownMenuItem(text = { Text(stringResource(R.string.shell_edit_area, area.name)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { pickerOpen = false; editor = Editor.Area(area) })
                            }
                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_add_area)) }, leadingIcon = { Icon(Icons.Filled.Add, null) }, onClick = { pickerOpen = false; editor = Editor.Area(null) })
                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_manage_areas)) }, leadingIcon = { Icon(Icons.Filled.Tune, null) }, onClick = { pickerOpen = false; showAreas = true })
                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_settings)) }, leadingIcon = { Icon(Icons.Filled.Settings, null) }, onClick = { pickerOpen = false; showAccount = true })
                        }
                    }
                    MonthControl(month, { vm.month.value = it })
                    Box {
                        val newTransaction = { editor = Editor.Transaction(null, selected) }
                        when (tab) {
                            1 -> TransactionsMenu(vm, onNewTransaction = newTransaction) { open ->
                                RoundBarButton(stringResource(R.string.shell_transaction_actions), open) { PlusIcon() }
                            }
                            4 -> RoundBarButton(stringResource(R.string.shell_create_fixed), { editor = Editor.Fixed(null, selected) }) { PlusIcon() }
                            else -> {
                                RoundBarButton(
                                    when (tab) { 0 -> stringResource(R.string.shell_quick_actions); 2 -> stringResource(R.string.shell_budget_actions); else -> stringResource(R.string.shell_savings_actions) },
                                    { menuOpen = true },
                                ) { PlusIcon() }
                                DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                                    when (tab) {
                                        0 -> {
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_statistics)) }, leadingIcon = { Icon(Icons.Filled.Timeline, null) }, onClick = { menuOpen = false; sub = "stats" })
                                            androidx.compose.material3.HorizontalDivider()
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_transaction)) }, leadingIcon = { Icon(Icons.Filled.NorthEast, null) }, onClick = { menuOpen = false; newTransaction() })
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_budget)) }, leadingIcon = { Icon(Icons.Filled.BarChart, null) }, onClick = { menuOpen = false; editor = Editor.BudgetItem(null, selected) })
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_fixed)) }, leadingIcon = { Icon(Icons.Filled.EventRepeat, null) }, onClick = { menuOpen = false; tab = 4; editor = Editor.Fixed(null, selected) })
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_goal)) }, leadingIcon = { Icon(Icons.Filled.TrackChanges, null) }, onClick = { menuOpen = false; tab = 3; editor = Editor.Saving(null, selected) })
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_reserve)) }, leadingIcon = { Icon(Icons.Filled.Payments, null) }, onClick = { menuOpen = false; tab = 3; editor = Editor.Saving(null, selected, asReserve = true) })
                                        }
                                        2 -> {
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_budget)) }, leadingIcon = { Icon(Icons.Filled.Add, null) }, onClick = { menuOpen = false; editor = Editor.BudgetItem(null, selected) })
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_manage_budgets)) }, leadingIcon = { Icon(Icons.Filled.SwapVert, null) }, onClick = { menuOpen = false; budgetSort = true })
                                            androidx.compose.material3.HorizontalDivider()
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_archived_budgets)) }, leadingIcon = { Icon(Icons.Filled.Archive, null) }, onClick = { menuOpen = false; sub = "archive-budgets" })
                                        }
                                        else -> {
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_goal)) }, leadingIcon = { Icon(Icons.Filled.TrackChanges, null) }, onClick = { menuOpen = false; editor = Editor.Saving(null, selected) })
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_new_reserve)) }, leadingIcon = { Icon(Icons.Filled.Payments, null) }, onClick = { menuOpen = false; editor = Editor.Saving(null, selected, asReserve = true) })
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_manage)) }, leadingIcon = { Icon(Icons.Filled.SwapVert, null) }, onClick = { menuOpen = false; goalSort = true })
                                            androidx.compose.material3.HorizontalDivider()
                                            DropdownMenuItem(text = { Text(stringResource(R.string.shell_archive)) }, leadingIcon = { Icon(Icons.Filled.Archive, null) }, onClick = { menuOpen = false; sub = "archive" })
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                var drag by remember { mutableStateOf(0f) }
                Box(
                    Modifier.weight(1f).fillMaxWidth().pointerInput(tab, month) {
                        if (tab == 0) detectHorizontalDragGestures(
                            onDragStart = { drag = 0f },
                            onDragEnd = {
                                if (drag > 160f) vm.month.value = month.minusMonths(1)
                                else if (drag < -160f) vm.month.value = month.plusMonths(1)
                            },
                        ) { _, amount -> drag += amount }
                    },
                ) {
                    // Unten bleibt Platz für die schwebende Tableiste.
                    Box(Modifier.fillMaxSize().padding(bottom = 88.dp)) {
                        when (tab) {
                            0 -> {
                                val values by vm.settings.values.collectAsState()
                                val pro by vm.isPro.collectAsState()
                                var dismissed by remember { mutableStateOf(vm.settings.dismissedReview) }
                                val today = java.time.LocalDate.now()
                                val lastMonth = java.time.YearMonth.from(today).minusMonths(1)
                                val lastMonthHasData = snapshot.transactions.any {
                                    java.time.YearMonth.from(it.bookedAt.atZone(java.time.ZoneId.systemDefault())) == lastMonth
                                }
                                val reviewKey = de.pasukistudio.elyrabudget.pro.ProMoments.monthReviewKey(today, dismissed, pro, lastMonthHasData)
                                OverviewScreen(
                                    snapshot, vm.repo, selected, month, { vm.month.value = it }, { editor = it }, { tab = it },
                                    name = values.name, reviewKey = reviewKey,
                                    onReview = { sub = "stats" },
                                    onDismissReview = { reviewKey?.let { dismissed = it; vm.settings.dismissedReview = it } },
                                )
                            }
                            1 -> TransactionsScreen(snapshot, selected, month, { vm.month.value = it }, { editor = it }, { vm.deleteTransaction(it) })
                            2 -> BudgetsScreen(snapshot, selected, month, { vm.month.value = it }, { editor = it }, { sub = "budget:" + it.id }, { vm.repo.reorder(de.pasukistudio.elyrabudget.data.Table.BUDGETS, it) }, budgetSort, { budgetSort = it }, { vm.repo.archiveBudget(it, true) }, { vm.repo.deleteBudget(it) })
                            3 -> SavingsScreen(snapshot, selected, month, { editor = it }, { sub = "goal:" + it }, { vm.repo.reorder(de.pasukistudio.elyrabudget.data.Table.SAVINGS_GOALS, it) }, goalSort, { goalSort = it }, { vm.repo.archiveGoal(it, true) }, { vm.repo.deleteGoal(it) })
                            else -> FixedCostsScreen(snapshot, vm.repo, selected, { editor = it })
                        }
                    }
                }
            }
            FloatingTabBar(tab, { tab = it }, Modifier.align(androidx.compose.ui.Alignment.BottomCenter).navigationBarsPadding().padding(start = 20.dp, end = 20.dp, bottom = 8.dp))
            SnackbarHost(snackbar, Modifier.align(androidx.compose.ui.Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 96.dp))
        }
    }

    ProUpgradeSheet(vm)
    if (showAreas) AreaManagementSheet(vm, snapshot, onEdit = { editor = Editor.Area(it) }, onClose = { showAreas = false })

    val close = { editor = null }
    androidx.compose.runtime.CompositionLocalProvider(LocalAppVm provides vm) {
    when (val e = editor) {
        is Editor.Transaction -> TransactionEditor(e, snapshot, vm, close)
        is Editor.BudgetItem -> BudgetEditor(e, snapshot, vm.repo, close)
        is Editor.Fixed -> FixedCostEditor(e, snapshot, vm.repo, close)
        is Editor.Saving -> GoalEditor(e, snapshot, vm.repo, close)
        is Editor.Area -> AreaEditor(e, snapshot, vm, close)
        is Editor.Contribution -> ContributionEditor(e, snapshot, vm.repo, close)
        is Editor.MonthlyBudget -> MonthlyBudgetEditor(e, snapshot, vm.repo, close)
        null -> Unit
    }
    }
}
