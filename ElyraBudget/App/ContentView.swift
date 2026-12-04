// xcode: set sdk=iOS

import SwiftData
import CloudKit
import StoreKit
import SwiftUI
import os


struct ContentView: View {

    /// Preview-only switch that renders the onboarding inline in Canvas.
    /// Production callers keep the default value and use the normal startup flow.
    let showsOnboardingPreview: Bool

    init(showsOnboardingPreview: Bool = false) {
        self.showsOnboardingPreview = showsOnboardingPreview
    }

    // MARK: - SwiftData

    @Environment(\.modelContext)
    var modelContext

    @Query var userSettings: [UserSettings]
    @Query(
        filter: #Predicate<BudgetGroup> { !$0.isArchived },
        sort: [
            SortDescriptor<BudgetGroup>(\.sortOrder),
            SortDescriptor<BudgetGroup>(\.createdAt)
        ]
    )
    var budgetGroups: [BudgetGroup]
    // Shared areas must continue syncing after they are archived. The active
    // query above is intentionally kept for the visible app UI.
    @Query(
        sort: [
            SortDescriptor<BudgetGroup>(\.sortOrder),
            SortDescriptor<BudgetGroup>(\.createdAt)
        ]
    )
    var allBudgetGroups: [BudgetGroup]
    @Query(sort: [SortDescriptor<Budget>(\.sortOrder)])
    var budgets: [Budget]
    @Query(sort: [SortDescriptor<FixedCost>(\.createdAt)])
    var fixedCosts: [FixedCost]
    @Query(sort: [SortDescriptor<SavingsGoal>(\.createdAt)])
    var savingsGoals: [SavingsGoal]
    @Query(sort: [SortDescriptor<Transaction>(\.date)])
    var transactions: [Transaction]
    @Query(sort: [SortDescriptor<SavingsContribution>(\.date)])
    var savingsContributions: [SavingsContribution]

    var appCurrencyCode: String {
        userSettings.first?.currencyRawValue ?? AppCurrency.eur.rawValue
    }

    // MARK: - Environment

    @Environment(\.colorScheme)
    var systemColorScheme
    @Environment(\.scenePhase)
    var scenePhase
    @Environment(\.requestReview)
    var requestReview

    // MARK: - Navigation & Sheets

    @State var selectedSection: AppSection = .overview
    @State var selectedDate = Date()

    @State var showingMonthPicker = false
    @State var showingBudgetEditor = false
    @State var showingBudgetManagement = false
    @State var showingArchivedBudgets = false
    @State var showingTransactionEditor = false
    @State var showingTransactionSearch = false
    @State var requestedTransactionToolbarAction: TransactionToolbarAction?
    @State var requestingFixedCostEditor = false
    @State var requestingSavingsGoalEditor = false
    @State var requestingSavingsReserveEditor = false
    @State var showingSavingsManagement = false
    @State var showingArchivedSavings = false
    @State var selectedBudgetGroup: BudgetGroup?
    @AppStorage("elyraBudget.selectedBudgetGroupID")
    var persistedSelectedBudgetGroupID = ""
    @State var showingBudgetGroupManagement = false
    @State var showingNewBudgetGroupEditor = false
    @State var editingBudgetGroup: BudgetGroup?
    @State var showingMonthlyBudgetPrompt = false
    @State var showingSettings = false
    @State var showingOnboarding = false
    @State var showingReturningUserOnboardingPrompt = false
    @State var hasCompletedInitialStartup = false
    @State var initialCloudKitImportTimedOut = false
    @State var hasNoICloudAccount = false
    @State var showingContinueWithoutImportConfirmation = false
    @AppStorage("elyraBudget.cloudKitBootstrapCompleted")
    var cloudKitBootstrapCompleted = false
    @State var showingOverviewAnalytics = false
    @State var showingOverviewProUpgrade = false
    @AppStorage("elyraBudgetAppLaunchCount")
    var appLaunchCount = 0
    @State var hasCountedCurrentLaunch = false
    #if ACCOUNT
    @AppStorage(SwitchStage.introSeenKey) var switchIntroSeen = false
    @AppStorage(SwitchStage.reminderSeenKey) var switchReminderSeen = false
    #endif
    @State var sharedSyncInProgress = false
    @State var sharedSyncRequestedWhileBusy = false
    @Environment(CloudKitSyncMonitor.self)
    var cloudKitSyncMonitor
    @Environment(ProAccessManager.self)
    var proAccess

    // MARK: - Hauptansicht

    var body: some View {
        Group {
            if showsOnboardingPreview {
                OnboardingView(group: nil)
            } else if !hasCompletedInitialStartup {
                startupView
            } else {
                #if os(macOS)
                if proAccess.requiresMacPro {
                    MacProRequiredView()
                } else {
                    macLayout
                }
                #else
                iOSLayout
                #endif
            }
        }
        .environment(\.appCurrencyCode, appCurrencyCode)
        .sheet(isPresented: $showingBudgetGroupManagement, onDismiss: {
            if selectedBudgetGroup?.isArchived == true {
                selectedBudgetGroup = nil
                restoreSelectedBudgetGroup()
            }
        }) {
            BudgetGroupManagementView(selectedGroup: $selectedBudgetGroup)
        }
        .sheet(item: $editingBudgetGroup) { group in
            BudgetGroupEditorView(group: group)
        }
        .onReceive(NotificationCenter.default.publisher(for: .elyraAreaWillBeRemoved)) { note in
            guard let id = note.object as? UUID, selectedBudgetGroup?.id == id else { return }
            selectedBudgetGroup = budgetGroups.first { $0.id != id && !$0.isArchived }
        }
        .sheet(isPresented: $showingNewBudgetGroupEditor) {
            BudgetGroupEditorView(group: nil) { createdGroup in
                selectedBudgetGroup = createdGroup
            }
        }
        .sheet(isPresented: $showingMonthlyBudgetPrompt) {
            MonthlyBudgetEditorView(
                selectedGroup: selectedBudgetGroup,
                selectedDate: .now,
                isMonthlyStartPrompt: true
            )
        }
        .task {
            #if DEBUG
            // Only with the temporary store of a test run.
            if !AppRuntimeConfiguration.isCloudKitEnabled() {
                DemoData.seedIfRequested(modelContext)
            }
            #endif
            if cloudKitSyncMonitor.isCloudKitEnabled {
                CloudKitSharedAreaService.hydrateDeletionStore(modelContext: modelContext)
                CloudKitSharedAreaService.cleanupDeletionStore(modelContext: modelContext)
                await CloudKitSharedAreaService.retryPendingSharedAreaDeletions()
            }
            // Existing installations predate this marker. Their launch count
            // lets us initialize the marker without treating an app update as
            // a reinstall. A true reinstall resets both local values.
            let awaitingInitialCloudKitImport = UserDefaults.standard.bool(
                forKey: "elyraBudget.awaitingInitialCloudKitImport"
            )
            let isFreshLocalInstall = !cloudKitBootstrapCompleted
                && (appLaunchCount == 0 || awaitingInitialCloudKitImport)
            var initialImportFinished = true
            if isFreshLocalInstall {
                // Without iCloud (after the switch, or in a test run) there is
                // nothing to wait for.
                if cloudKitSyncMonitor.isCloudKitEnabled {
                    initialImportFinished = await cloudKitSyncMonitor.waitForInitialImport()
                }
                if initialImportFinished {
                    await completeInitialCloudKitBootstrap()
                } else {
                    UserDefaults.standard.set(
                        true,
                        forKey: "elyraBudget.awaitingInitialCloudKitImport"
                    )
                    AppLogger.persistence.error(
                        "Initialer iCloud-Import wurde nicht innerhalb des Sicherheitsfensters bestätigt. Es wird kein neuer Standardbereich angelegt."
                    )
                }
            } else {
                UserDefaults.standard.set(
                    false,
                    forKey: "elyraBudget.awaitingInitialCloudKitImport"
                )
            }
            restoreSelectedBudgetGroup()
            if !isFreshLocalInstall || initialImportFinished {
                ensureAtLeastOneActiveBudgetGroup()
            }
            if shouldOfferOnboardingAgain(
                isFreshLocalInstall: isFreshLocalInstall,
                initialImportFinished: initialImportFinished
            ) {
                showingReturningUserOnboardingPrompt = true
            } else if !isFreshLocalInstall || initialImportFinished {
                presentOnboardingIfNeeded()
                scheduleMonthlyBudgetPromptIfNeeded()
            }
            if !isFreshLocalInstall || initialImportFinished {
                hasCompletedInitialStartup = true
                cloudKitBootstrapCompleted = true
                UserDefaults.standard.set(
                    false,
                    forKey: "elyraBudget.awaitingInitialCloudKitImport"
                )
            } else {
                // Keep the app behind the startup gate until SwiftData's
                // first CloudKit import is confirmed. This prevents a fresh
                // install from creating local records that race the incoming
                // records of an existing iOS user.
                initialCloudKitImportTimedOut = true
            }

            await proAccess.refreshEntitlement()
            guard hasCompletedInitialStartup else { return }
            await importPendingCloudKitShareIfNeeded()
            await runPostBootstrapStartupWork()
        }
        .task {
            await proAccess.listenForTransactionUpdates()
        }
        // A switch in the settings takes effect at once.
        .onChange(of: notificationPlanKey) { _, _ in
            if hasCompletedInitialStartup { rescheduleAppNotifications() }
        }
        .onChange(of: showingOnboarding) { _, isShowing in
            // Asks for permission once the onboarding is closed.
            if !isShowing, hasCompletedInitialStartup { rescheduleAppNotifications() }
        }
        .task(id: scenePhase) {
            await runSharedAreaSyncLoop()
        }
        .onChange(of: scenePhase) { _, newPhase in
            handleScenePhaseChange(newPhase)
        }
        #if ACCOUNT
        .backendSync()
        .accountTakeover()
        .accountSwitchPage(
            ready: hasCompletedInitialStartup
                && !showingOnboarding
                && !showingReturningUserOnboardingPrompt
                && !showingMonthlyBudgetPrompt
                && !(transactions.isEmpty && fixedCosts.isEmpty && savingsGoals.isEmpty && budgets.isEmpty)
        )
        #endif
        .modifier(WhatsNewModifier(
            ready: hasCompletedInitialStartup
                && !showingOnboarding
                && !showingReturningUserOnboardingPrompt
                && !showingMonthlyBudgetPrompt
                && !switchPageComesFirst,
            isSetUp: !userSettings.isEmpty
        ))
        // The first area of a new user is only created by the onboarding.
        .onChange(of: budgetGroups.map(\.id)) { _, _ in
            if hasCompletedInitialStartup { restoreSelectedBudgetGroup() }
        }
        .onChange(of: selectedBudgetGroup?.id) { _, newID in
            persistedSelectedBudgetGroupID = newID?.uuidString ?? ""
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .elyraBudgetCloudKitShareAccepted),
            perform: handleCloudKitShareAccepted
        )
        .onReceive(
            NotificationCenter.default.publisher(for: .elyraSharedAreaRemoteChange)
        ) { _ in
            // A silent push says the other participant changed something.
            Task { await syncSharedAreasIfNeeded() }
        }
        .onChange(of: cloudKitSyncMonitor.status) { _, status in
            switch status {
            case .failed:
                UserDefaults.standard.set(true, forKey: "elyraBudget.syncFailureActive")
                guard userSettings.first?.syncErrorNotificationsEnabled ?? true else { return }
                Task {
                    await AppNotificationScheduler.scheduleSyncError(
                        message: cloudKitSyncMonitor.errorMessage ?? "Bitte prüfe deine iCloud-Verbindung.",
                        enabled: true
                    )
                }
            case .succeeded where UserDefaults.standard.bool(forKey: "elyraBudget.syncFailureActive"):
                UserDefaults.standard.set(false, forKey: "elyraBudget.syncFailureActive")
                Task {
                    await AppNotificationScheduler.scheduleSyncRecovery(
                        enabled: userSettings.first?.syncRecoveryNotificationsEnabled ?? true
                    )
                }
            default:
                break
            }
        }
    }
}
