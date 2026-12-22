package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.notify.AskAfterSavingBudget
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.capture.CaptureInbox
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.notify.LocalNotificationAsk
import de.pasukistudio.elyrabudget.notify.rememberNotificationAsk

@Composable
fun ElyraApp(vm: AppViewModel) {
    val snapshot by vm.snapshot.collectAsState()
    val selected by vm.selectedHousehold.collectAsState()
    val month by vm.month.collectAsState()
    val selectedDay by vm.selectedDay.collectAsState()
    var tab by rememberSaveable { mutableStateOf(ShellTab.OVERVIEW) }
    var planSection by rememberSaveable { mutableStateOf(PlanSection.SAVINGS) }
    /** Die offene Unterseite je Tab, leer für keine: Jeder Tab behält seine. */
    var pages by rememberSaveable { mutableStateOf(List(ShellTab.entries.size) { "" }) }
    fun openPage(page: String, on: ShellTab = tab) { pages = pages.mapIndexed { index, old -> if (index == on.ordinal) page else old } }
    var archive by rememberSaveable { mutableStateOf<String?>(null) }
    var showSettings by rememberSaveable { mutableStateOf(false) }
    var capturing by rememberSaveable { mutableStateOf(false) }
    var scanning by rememberSaveable { mutableStateOf(false) }
    var editor by remember { mutableStateOf<Editor?>(null) }
    var showAreas by rememberSaveable { mutableStateOf(false) }
    val notificationAsk = rememberNotificationAsk { vm.settings.notifications.values.value.budget }
    /** Was eben von Hand gebucht wurde, zum Zurücknehmen anbieten. */
    fun offerBooked(ids: List<String>) = vm.undo.offer(
        ids.mapNotNull { id -> vm.store.get(Table.TRANSACTIONS, id)?.let(Tx::of) }.map { tx ->
            BookingUndo.Booked(tx.id, snapshot.fixedCost(tx.fixedCostId)?.title ?: tx.title, tx.fixedCostOccurrence ?: tx.date)
        },
    )
    val deleteTransaction = { id: String -> vm.undo.offer(vm.deleteTransaction(id)) }

    // Ein Bereich, der verschwunden ist, darf nicht ausgewählt bleiben.
    LaunchedEffect(snapshot.households, selected) {
        if (selected != null && snapshot.household(selected) == null) vm.selectedHousehold.value = null
    }
    AccountSwitchDialog(vm)

    var onboarding by remember { mutableStateOf(!vm.settings.onboardingDone && vm.repo.isFresh()) }
    var whatsNew by remember { mutableStateOf(WhatsNew.shouldShow(vm.settings.whatsNewSeen, vm.settings.onboardingDone)) }
    LaunchedEffect(Unit) { if (!vm.settings.onboardingDone && !vm.repo.isFresh()) { vm.settings.onboardingDone = true; vm.settings.whatsNewSeen = WhatsNew.VERSION } }
    val inbox = CaptureInbox.get(LocalContext.current)
    // Zum Monatsanfang: Ist für den Bereich noch kein Budget festgelegt, fragt die App einmal danach (wie iOS).
    LaunchedEffect(snapshot.households, selected, onboarding, whatsNew) {
        if (onboarding || whatsNew || editor != null || capturing || showSettings || inbox.isBusy) return@LaunchedEffect
        val area = snapshot.household(selected) ?: snapshot.households.firstOrNull { !it.isArchived } ?: return@LaunchedEffect
        val thisMonth = java.time.YearMonth.now()
        val key = MonthlyBudgetPrompt.key(area.id, thisMonth)
        if (MonthlyBudgetPrompt.isDue(area, thisMonth, snapshot.allocations[area.id to thisMonth], vm.settings.monthlyPromptShown(key))) {
            vm.settings.markMonthlyPrompt(key)
            editor = Editor.MonthlyBudget(area, thisMonth, isPrompt = true)
        }
    }
    if (onboarding) { OnboardingScreen(vm) { onboarding = false }; return }
    val context = LocalContext.current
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
    if (whatsNew) WhatsNewSheet { whatsNew = false; vm.settings.whatsNewSeen = WhatsNew.VERSION }
    val activeAreas = snapshot.households.filter { !it.isArchived }
    // Wie in der iOS-App ist immer ein Bereich gewählt.
    LaunchedEffect(activeAreas.map { it.id }, selected) {
        if (selected == null) activeAreas.firstOrNull()?.let { vm.selectedHousehold.value = it.id }
    }
    val current = snapshot.household(selected)
    val holder = rememberSaveableStateHolder()
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        val page = pages[tab.ordinal]
        val leave = { openPage("") }
        /** Eine Unterseite gilt nur für den Bereich, der gerade gewählt ist. */
        fun shown(household: String?) = household != null && (selected == null || household == selected)
        val openBudget = snapshot.budget(page.removePrefix(PAGE_BUDGET)).takeIf { page.startsWith(PAGE_BUDGET) }
        val openGoal = snapshot.goal(page.removePrefix(PAGE_GOAL)).takeIf { page.startsWith(PAGE_GOAL) }
        holder.SaveableStateProvider("$tab/$page") {
            when {
                page == PAGE_STATISTICS -> StatisticsScreen(vm, snapshot, selected, month, vm::showMonth, leave)
                openBudget != null && shown(openBudget.householdId) ->
                    BudgetDetailScreen(snapshot, openBudget, month, { editor = it }, leave, onDelete = deleteTransaction)
                openGoal != null && shown(openGoal.householdId) -> GoalDetailScreen(vm, snapshot, openGoal.id, { editor = it }, leave)
                else -> {
                    LaunchedEffect(page) { if (page.isNotEmpty()) leave() }
                    var sorting by remember { mutableStateOf(false) }
                    RootScreen(
                        title = stringResource(tab.titleRes),
                        areaMenu = {
                            AreaMenu(
                                activeAreas, current, onSelect = { vm.selectedHousehold.value = it.id }, onEdit = { editor = Editor.Area(it) },
                                onAdd = { editor = Editor.Area(null) }, onManage = { showAreas = true },
                            )
                        },
                        onSettings = { showSettings = true },
                        month = month.takeIf { tab != ShellTab.PLAN }, onMonth = vm::showMonth,
                        actions = when {
                            tab == ShellTab.TRANSACTIONS -> { {
                                TransactionsMenu(vm) { open -> RoundBarButton(stringResource(R.string.shell_transaction_actions), open) { BarIcon("ellipsis") } }
                            } }
                            tab == ShellTab.BUDGETS -> { {
                                ManageMenu(
                                    stringResource(R.string.shell_budget_actions), stringResource(R.string.shell_manage_budgets),
                                    stringResource(R.string.shell_archived_budgets), { sorting = true }, { archive = ARCHIVE_BUDGETS },
                                )
                            } }
                            tab == ShellTab.PLAN && planSection == PlanSection.SAVINGS -> { {
                                ManageMenu(
                                    stringResource(R.string.shell_savings_actions), stringResource(R.string.shell_manage),
                                    stringResource(R.string.shell_archive), { sorting = true }, { archive = ARCHIVE_ALL },
                                )
                            } }
                            else -> null
                        },
                    ) {
                        when (tab) {
                            ShellTab.OVERVIEW -> {
                                val pro by vm.isPro.collectAsState()
                                var dismissed by remember { mutableStateOf(vm.settings.dismissedReview) }
                                val today = java.time.LocalDate.now()
                                val lastMonth = java.time.YearMonth.from(today).minusMonths(1)
                                val lastMonthHasData = snapshot.transactions.any {
                                    java.time.YearMonth.from(it.bookedAt.atZone(java.time.ZoneId.systemDefault())) == lastMonth
                                }
                                val reviewKey = de.pasukistudio.elyrabudget.pro.ProMoments.monthReviewKey(today, dismissed, pro, lastMonthHasData)
                                Box(Modifier.fillMaxSize().monthSwipe { vm.showMonth(month.plusMonths(it.toLong())) }) {
                                    OverviewScreen(
                                        vm, snapshot, selected, month, { editor = it }, onBudget = { openPage(PAGE_BUDGET + it.id) },
                                        onOpen = { target ->
                                            when (target) {
                                                OverviewTarget.BUDGETS -> tab = ShellTab.BUDGETS
                                                OverviewTarget.TRANSACTIONS -> tab = ShellTab.TRANSACTIONS
                                                OverviewTarget.SAVINGS -> { planSection = PlanSection.SAVINGS; tab = ShellTab.PLAN }
                                                OverviewTarget.FIXED_COSTS -> { planSection = PlanSection.FIXED_COSTS; tab = ShellTab.PLAN }
                                            }
                                        },
                                        onStatistics = { openPage(PAGE_STATISTICS) }, reviewKey = reviewKey,
                                        onDismissReview = { reviewKey?.let { dismissed = it; vm.settings.dismissedReview = it } },
                                        onBooked = { id, _, _ -> offerBooked(listOf(id)) },
                                    )
                                }
                            }
                            ShellTab.TRANSACTIONS -> TransactionsScreen(snapshot, selected, month, selectedDay, vm::showMonth, vm::showDay, { editor = it }, deleteTransaction)
                            ShellTab.BUDGETS -> BudgetsScreen(
                                snapshot, selected, month, { editor = it }, { openPage(PAGE_BUDGET + it.id) }, { vm.repo.reorder(Table.BUDGETS, it) },
                                sorting, { sorting = it }, { vm.repo.archiveBudget(it, true) }, { vm.repo.deleteBudget(it) }, onShown = { vm.repo.purgeHidden() },
                            )
                            ShellTab.PLAN -> PlanScreen(
                                planSection, { planSection = it },
                                savings = { header ->
                                    SavingsScreen(
                                        snapshot, selected, { editor = it }, { openPage(PAGE_GOAL + it) },
                                        { vm.repo.reorder(Table.SAVINGS_GOALS, it) }, sorting, { sorting = it },
                                        { vm.repo.archiveGoal(it, true) }, { vm.repo.deleteGoal(it) }, header,
                                    )
                                },
                                fixedCosts = { header -> FixedCostsScreen(snapshot, vm.repo, selected, { editor = it }, header, onBooked = ::offerBooked) },
                            )
                        }
                    }
                }
            }
        }
        FloatingTabBar(
            tab,
            // Noch ein Tipp auf den offenen Tab führt aus der Unterseite zurück.
            onSelect = { if (it == tab) leave() else tab = it }, onCapture = { scanning = false; capturing = true },
            Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(start = 16.dp, end = 16.dp, bottom = 8.dp),
        )
        BookingUndoBar(vm.undo, vm.repo, Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 72.dp))
    }

    if (showSettings) AppSheet({ showSettings = false }, full = true) { dismiss -> AccountScreen(vm, onBack = dismiss, onEdit = { editor = it }) }
    archive?.let { page -> ArchiveScreen(snapshot, vm.repo, { archive = null }, budgetsOnly = page == ARCHIVE_BUDGETS, household = selected) }
    if (capturing) CaptureSheet(
        // Der Tag gilt nur dort, wo er zu sehen ist.
        vm, current, selectedDay.takeIf { tab == ShellTab.TRANSACTIONS }, scanning, onOpen = { editor = it }, onClose = { capturing = false },
    )
    ProUpgradeSheet(vm)
    if (showAreas) AreaManagementSheet(vm, snapshot, onEdit = { editor = Editor.Area(it) }, onNew = { editor = Editor.Area(null) }, onClose = { showAreas = false })

    // Ein Editor aus „Erfassen“ liegt über den Kacheln: Zurück zeigt sie wieder, Speichern schließt beides.
    val close = {
        // Gespeichert oder verworfen: Die vorgemerkte Zahlung ist damit erledigt.
        (editor as? Editor.Transaction)?.payment?.let(inbox::finish)
        editor = null; capturing = false
    }
    CaptureHost(
        vm, snapshot, current?.takeIf { !it.isArchived } ?: activeAreas.firstOrNull(), ready = !whatsNew, editorOpen = editor != null,
        onOpen = { capturing = false; editor = it }, onScan = { scanning = true; capturing = true },
    )
    AskAfterSavingBudget(vm, editing = editor is Editor.BudgetItem)
    val back = if (capturing) ({ editor = null }) else null
    androidx.compose.runtime.CompositionLocalProvider(LocalAppVm provides vm, LocalCaptureBack provides back, LocalNotificationAsk provides notificationAsk) {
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

private const val PAGE_STATISTICS = "stats"
private const val PAGE_BUDGET = "budget:"
private const val PAGE_GOAL = "goal:"
private const val ARCHIVE_BUDGETS = "budgets"
private const val ARCHIVE_ALL = "all"

/** Das Menü „…“ mit Verwalten und Archiv, für Budgets und Sparen. */
@Composable
private fun ManageMenu(title: String, manage: String, archive: String, onManage: () -> Unit, onArchive: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        RoundBarButton(title, { open = true }) { BarIcon("ellipsis") }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            MenuAction(manage, "arrow.up.arrow.down") { open = false; onManage() }
            MenuAction(archive, "archivebox") { open = false; onArchive() }
        }
    }
}
