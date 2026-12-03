package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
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

private data class Tab(val title: String, val icon: ImageVector)

private val tabs = listOf(
    Tab("Übersicht", Icons.Filled.Dashboard),
    Tab("Buchungen", Icons.Filled.Receipt),
    Tab("Budgets", Icons.Filled.PieChart),
    Tab("Sparen", Icons.Filled.Savings),
    Tab("Fixkosten", Icons.Filled.Autorenew),
)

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
    var pickerOpen by remember { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }
    var sub by remember { mutableStateOf<String?>(null) }
    val snackbar = remember { SnackbarHostState() }

    // Ein Bereich, der verschwunden ist, darf nicht ausgewählt bleiben.
    LaunchedEffect(snapshot.households, selected) {
        if (selected != null && snapshot.household(selected) == null) vm.selectedHousehold.value = null
    }
    LaunchedEffect(session) { if (session != null) showAccount = false }

    androidx.activity.compose.BackHandler(enabled = showAccount && sub == null) { showAccount = false }
    var onboarding by remember { mutableStateOf(!vm.settings.onboardingDone && vm.repo.isFresh()) }
    var whatsNew by remember { mutableStateOf(vm.settings.onboardingDone && vm.settings.whatsNewSeen != de.pasukistudio.elyrabudget.BuildConfigInfo.VERSION) }
    LaunchedEffect(Unit) { if (!vm.settings.onboardingDone && !vm.repo.isFresh()) { vm.settings.onboardingDone = true; vm.settings.whatsNewSeen = de.pasukistudio.elyrabudget.BuildConfigInfo.VERSION } }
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
            subId == "stats" -> StatisticsScreen(vm, snapshot, selected, month, { vm.month.value = it }, { sub = null })
            subId == "archive" -> ArchiveScreen(snapshot, vm.repo, { sub = null })
            subId.startsWith("goal:") -> GoalDetailScreen(vm, snapshot, subId.removePrefix("goal:"), { editor = it }, { sub = null })
            openBudget != null -> BudgetDetailScreen(snapshot, openBudget, month, { vm.month.value = it }, { editor = it }, { sub = null })
            else -> sub = null
        }
    } else if (showAccount) {
        AccountScreen(vm, onBack = { showAccount = false }, onEdit = { editor = it })
    } else {
        Scaffold(
            snackbarHost = { SnackbarHost(snackbar) },
            topBar = {
                TopAppBar(
                    title = {
                        Box {
                            TextButton(onClick = { pickerOpen = true }) {
                                Text(snapshot.household(selected)?.name ?: "Alle Bereiche")
                                Icon(Icons.Filled.ArrowDropDown, null)
                            }
                            DropdownMenu(expanded = pickerOpen, onDismissRequest = { pickerOpen = false }) {
                                DropdownMenuItem(text = { Text("Alle Bereiche") }, onClick = { vm.selectedHousehold.value = null; pickerOpen = false })
                                for (household in snapshot.households.filter { !it.isArchived }) {
                                    DropdownMenuItem(text = { Text(household.name) }, onClick = { vm.selectedHousehold.value = household.id; pickerOpen = false })
                                }
                                androidx.compose.material3.HorizontalDivider()
                                snapshot.household(selected)?.let { current ->
                                    DropdownMenuItem(text = { Text("„${current.name}“ bearbeiten") }, onClick = { pickerOpen = false; editor = Editor.Area(current) })
                                }
                                DropdownMenuItem(text = { Text("Neuer Bereich") }, onClick = { pickerOpen = false; editor = Editor.Area(null) })
                                DropdownMenuItem(text = { Text("Bereiche verwalten") }, onClick = { pickerOpen = false; showAccount = true })
                                DropdownMenuItem(text = { Text("Einstellungen") }, onClick = { pickerOpen = false; showAccount = true })
                            }
                        }
                    },
                    actions = {
                        if (tab == 1) TransactionsMenu(vm, onNewTransaction = { editor = Editor.Transaction(null, selected) })
                        Box {
                            IconButton(onClick = { menuOpen = true }) { Icon(Icons.Filled.MoreVert, "Mehr") }
                            DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                                DropdownMenuItem(text = { Text("Statistiken") }, onClick = { menuOpen = false; sub = "stats" })
                                DropdownMenuItem(text = { Text("Archiv") }, onClick = { menuOpen = false; sub = "archive" })
                            }
                        }
                        if (session != null) {
                            IconButton(onClick = { showAccount = true }) {
                                Icon(
                                    when {
                                        status.running -> Icons.Filled.Sync
                                        status.problems.isNotEmpty() -> Icons.Filled.CloudOff
                                        else -> Icons.Filled.CloudDone
                                    },
                                    "Konto",
                                )
                            }
                        } else {
                            IconButton(onClick = { showAccount = true }) { Icon(Icons.Filled.AccountCircle, "Konto") }
                        }
                    },
                )
            },
            bottomBar = {
                NavigationBar {
                    tabs.forEachIndexed { index, item ->
                        NavigationBarItem(
                            selected = tab == index, onClick = { tab = index },
                            icon = { Icon(item.icon, item.title) }, label = { Text(item.title, maxLines = 1) },
                        )
                    }
                }
            },
            floatingActionButton = {
                if (snapshot.households.any { !it.isArchived }) {
                    FloatingActionButton(containerColor = androidx.compose.material3.MaterialTheme.colorScheme.primary, contentColor = androidx.compose.ui.graphics.Color.White, onClick = {
                        editor = when (tab) {
                            2 -> Editor.BudgetItem(null, selected)
                            3 -> Editor.Saving(null, selected)
                            4 -> Editor.Fixed(null, selected)
                            else -> Editor.Transaction(null, selected)
                        }
                    }) { Icon(Icons.Filled.Add, "Neu") }
                }
            },
        ) { padding ->
            var drag by remember { mutableStateOf(0f) }
            Box(
                Modifier.padding(padding).fillMaxSize().pointerInput(tab, month) {
                    if (tab <= 2) detectHorizontalDragGestures(
                        onDragStart = { drag = 0f },
                        onDragEnd = {
                            if (drag > 160f) vm.month.value = month.minusMonths(1)
                            else if (drag < -160f) vm.month.value = month.plusMonths(1)
                        },
                    ) { _, amount -> drag += amount }
                },
            ) {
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
                    1 -> TransactionsScreen(snapshot, selected, month, { vm.month.value = it }, { editor = it }, { vm.repo.deleteTransaction(it) })
                    2 -> BudgetsScreen(snapshot, selected, month, { vm.month.value = it }, { editor = it }, { sub = "budget:" + it.id }, { vm.repo.reorder(de.pasukistudio.elyrabudget.data.Table.BUDGETS, it) })
                    3 -> SavingsScreen(snapshot, selected, { editor = it }, { sub = "goal:" + it }, { vm.repo.reorder(de.pasukistudio.elyrabudget.data.Table.SAVINGS_GOALS, it) })
                    else -> FixedCostsScreen(snapshot, vm.repo, selected, { editor = it })
                }
            }
        }
    }

    ProUpgradeSheet(vm)

    val close = { editor = null }
    when (val e = editor) {
        is Editor.Transaction -> TransactionEditor(e, snapshot, vm, close)
        is Editor.BudgetItem -> BudgetEditor(e, snapshot, vm.repo, close)
        is Editor.Fixed -> FixedCostEditor(e, snapshot, vm.repo, close)
        is Editor.Saving -> GoalEditor(e, snapshot, vm.repo, close)
        is Editor.Area -> AreaEditor(e, vm.repo, close)
        is Editor.Contribution -> ContributionEditor(e, vm.repo, close)
        is Editor.MonthlyBudget -> MonthlyBudgetEditor(e, snapshot, vm.repo, close)
        null -> Unit
    }
}
