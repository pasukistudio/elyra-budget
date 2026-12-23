// xcode: set sdk=iOS

import SwiftData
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

    /// The currency of the area on screen. Everything in an area is in its
    /// currency, whatever the person's own default is.
    var appCurrencyCode: String {
        selectedBudgetGroup?.currencyRawValue
            ?? userSettings.first?.currencyRawValue
            ?? AppCurrency.regionDefault().rawValue
    }

    // MARK: - Environment

    @Environment(\.colorScheme)
    var systemColorScheme
    @AppStorage(WhatsNew.seenKey) private var whatsNewSeenVersion = ""
    @Environment(\.scenePhase)
    var scenePhase
    @Environment(\.requestReview)
    var requestReview

    // MARK: - Navigation & Sheets

    @State var selectedSection: AppSection = .overview
    @State var selectedDate = Date()
    /// Set while overview and transactions show a single day.
    @State var selectedDay: Date?
    @State var showingCalendar = false

    @State var bookingUndo = BookingUndo()
    @State var showingBudgetEditor = false
    @State var showingBudgetManagement = false
    @State var showingArchivedBudgets = false
    @State var showingTransactionEditor = false
    @State var showingTransactionSearch = false
    @State var requestedTransactionToolbarAction: TransactionToolbarAction?
    @State var showingCapture = false
    @State var planSection: PlanSection = .savings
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
    @State var areaRemovalProblem: String?
    @State var showingOnboarding = false
    @State var showingReturningUserOnboardingPrompt = false
    @State var hasCompletedInitialStartup = false
    // The key keeps its old name: devices that ran before have it set.
    @AppStorage("elyraBudget.cloudKitBootstrapCompleted")
    var bootstrapCompleted = false
    @AppStorage("elyraBudgetAppLaunchCount")
    var appLaunchCount = 0
    @State var hasCountedCurrentLaunch = false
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
                iOSLayout
            }
        }
        .environment(\.appCurrencyCode, appCurrencyCode)
        .environment(bookingUndo)
        .sheet(isPresented: $showingBudgetGroupManagement, onDismiss: {
            if selectedBudgetGroup?.isArchived == true {
                selectedBudgetGroup = nil
                restoreSelectedBudgetGroup()
            }
        }) {
            BudgetGroupManagementView(selectedGroup: $selectedBudgetGroup)
        }
        .sheet(item: $editingBudgetGroup) { group in
            BudgetGroupEditorView(group: group, selectedDate: selectedDate)
        }
        .onReceive(NotificationCenter.default.publisher(for: .elyraAreaWillBeRemoved)) { note in
            guard let id = note.object as? UUID, selectedBudgetGroup?.id == id else { return }
            selectedBudgetGroup = budgetGroups.first { $0.id != id && !$0.isArchived }
        }
        .onReceive(NotificationCenter.default.publisher(for: .elyraAreaRemovalFailed)) { note in
            if let id = note.object as? UUID, let group = budgetGroups.first(where: { $0.id == id }) {
                selectedBudgetGroup = group
            }
            areaRemovalProblem = (note.userInfo?["message"] as? String) ?? ServerMessage.fallback
        }
        .alert("Das hat nicht geklappt", isPresented: Binding(
            get: { areaRemovalProblem != nil },
            set: { if !$0 { areaRemovalProblem = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(areaRemovalProblem ?? "")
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
            if !AppRuntimeConfiguration.usesPersistentStore() {
                DemoData.seedIfRequested(modelContext)
            }
            #endif
            // Left over from the time iCloud ran; nothing waits for it now.
            UserDefaults.standard.removeObject(forKey: "elyraBudget.awaitingInitialCloudKitImport")
            // Existing installations predate the marker. Their launch count
            // lets us initialize it without treating an app update as a
            // reinstall. A true reinstall resets both local values.
            let isFreshLocalInstall = !bootstrapCompleted && appLaunchCount == 0
            if isFreshLocalInstall {
                completeInitialBootstrap()
            }
            restoreSelectedBudgetGroup()
            ensureAtLeastOneActiveBudgetGroup()
            if shouldOfferOnboardingAgain(isFreshLocalInstall: isFreshLocalInstall) {
                showingReturningUserOnboardingPrompt = true
            } else {
                presentOnboardingIfNeeded()
                scheduleMonthlyBudgetPromptIfNeeded()
            }
            hasCompletedInitialStartup = true
            bootstrapCompleted = true

            await proAccess.refreshEntitlement()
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
            // What the onboarding set up is planned once it is closed.
            if !isShowing, hasCompletedInitialStartup { rescheduleAppNotifications() }
        }
        // A new booking counts for the daily digest and the budget warnings.
        .modifier(AfterSaving {
            if hasCompletedInitialStartup, !showingOnboarding { rescheduleAppNotifications() }
        })
        .onChange(of: scenePhase) { _, newPhase in
            handleScenePhaseChange(newPhase)
        }
        .paymentCapture(
            ready: hasCompletedInitialStartup
                && !showingOnboarding
                && !showingReturningUserOnboardingPrompt,
            selectedGroup: selectedBudgetGroup,
            accent: effectiveAccentColor,
            colorScheme: preferredColorScheme
        )
        .invitationCapture(
            ready: hasCompletedInitialStartup
                && !showingOnboarding
                && !showingReturningUserOnboardingPrompt,
            accent: effectiveAccentColor,
            colorScheme: preferredColorScheme
        )
        .backendSync()
        .proSharing()
        .accountTakeover()
        .modifier(WhatsNewModifier(
            ready: hasCompletedInitialStartup
                && !showingOnboarding
                && !showingReturningUserOnboardingPrompt
                && !showingMonthlyBudgetPrompt,
            isSetUp: !userSettings.isEmpty
        ))
        .ageAssurance(
            ready: hasCompletedInitialStartup
                && !showingOnboarding
                && !showingReturningUserOnboardingPrompt
                && !showingMonthlyBudgetPrompt
                // After "Neu in Elyra Budget".
                && !WhatsNew.shouldShow(seenVersion: whatsNewSeenVersion, isSetUp: !userSettings.isEmpty)
        )
        // The first area of a new user is only created by the onboarding.
        .onChange(of: budgetGroups.map(\.persistentModelID)) { _, _ in
            if hasCompletedInitialStartup { restoreSelectedBudgetGroup() }
        }
        .onChange(of: selectedBudgetGroup?.id) { _, newID in
            persistedSelectedBudgetGroupID = newID?.uuidString ?? ""
        }
        // Once more on the outside: the sheets attached above ("Neu in",
        // the start's monthly budget) lie beyond the tint of the layout.
        .tint(effectiveAccentColor)
    }
}
