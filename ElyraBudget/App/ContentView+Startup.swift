import CloudKit
import Foundation
import StoreKit
import SwiftData
import SwiftUI
import os

// Start- und Bootstrap-Ablauf inklusive Startansicht und iCloud-Import.
extension ContentView {
    func ensureDefaultBudgetGroupAfterCloudKitSync() async {
        // Give SwiftData a short grace period to publish imported objects
        // before creating a default group.
        for _ in 0..<6 {
            guard !Task.isCancelled else { return }

            let existingGroups: [BudgetGroup]
            do {
                existingGroups = try modelContext.fetch(FetchDescriptor<BudgetGroup>())
            } catch {
                AppLogger.persistence.error(
                    "Budgetbereiche konnten nach der CloudKit-Synchronisierung nicht geladen werden: \(error)"
                )
                return
            }

            if !existingGroups.isEmpty {
                ensureDefaultBudgetGroup()
                return
            }

            try? await Task.sleep(for: .milliseconds(500))
        }

        // A timeout must never be interpreted as an empty iCloud store. The
        // onboarding flow can still create the first local group explicitly.
        // This prevents a delayed CloudKit import from producing a duplicate
        // "Persönlich" group which could later be mistaken for user data.
    }

    func ensureDefaultBudgetGroup() {
        do {
            _ = try BudgetGroupMigration.ensureDefaultGroupAndMigrate(in: modelContext)
        } catch {
            AppLogger.persistence.error(
                "Standard-Budgetbereich konnte nicht erstellt werden: \(error)"
            )
        }
    }

    func ensureAtLeastOneActiveBudgetGroup() {
        do {
            try BudgetGroupMigration.ensureAtLeastOneActiveGroup(in: modelContext)
        } catch {
            AppLogger.persistence.error(
                "Aktiver Budgetbereich konnte nicht sichergestellt werden: \(error)"
            )
        }
    }

    func migrateBudgetStatusThresholds() {
        do {
            try BudgetGroupMigration.migrateBudgetStatusThresholds(in: modelContext)
        } catch {
            AppLogger.persistence.error(
                "Budgetstatus-Grenzwerte konnten nicht migriert werden: \(error)"
            )
        }
    }

    func restoreSelectedBudgetGroup() {
        guard selectedBudgetGroup == nil else { return }
        if !persistedSelectedBudgetGroupID.isEmpty {
            if let restoredGroup = budgetGroups.first(where: {
                $0.id.uuidString == persistedSelectedBudgetGroupID
            }) {
                selectedBudgetGroup = restoredGroup
                return
            }

            // The saved group may have been deleted or archived on another device.
            persistedSelectedBudgetGroupID = ""
        }

        selectedBudgetGroup = budgetGroups.first
    }

    func presentOnboardingIfNeeded() {
        guard !ProcessInfo.processInfo.arguments.contains("-ui-testing-skip-onboarding") else {
            return
        }
        // The name is optional; the saved profile shows the onboarding ran.
        guard userSettings.isEmpty else { return }
        #if ACCOUNT
        // Data fetched from the account is already set up.
        if UserDefaults.standard.bool(forKey: SwitchMemory.restoredKey) { return }
        #endif
        showingOnboarding = true
    }

    func scheduleMonthlyBudgetPromptIfNeeded() {
        guard !showingOnboarding,
              !showingReturningUserOnboardingPrompt,
              let group = selectedBudgetGroup,
              !group.isArchived,
              // With a standard budget the month is already set.
              group.standardMonthlyBudget <= 0,
              group.monthlyAllocation(for: .now) == nil else {
            return
        }

        let monthKey = Date.now.formatted(.dateTime.year().month())
        let key = "elyraBudget.monthlyBudgetPrompt.\(group.id.uuidString).\(monthKey)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        UserDefaults.standard.set(true, forKey: key)
        showingMonthlyBudgetPrompt = true
    }

    func shouldOfferOnboardingAgain(
        isFreshLocalInstall: Bool,
        initialImportFinished: Bool
    ) -> Bool {
        !ProcessInfo.processInfo.arguments.contains("-ui-testing-skip-onboarding")
            && isFreshLocalInstall
            && initialImportFinished
            && !userSettings.isEmpty
    }

    var startupView: some View {
        ZStack {
            #if os(iOS)
            Color(uiColor: .systemGroupedBackground)
            #else
            Color(nsColor: .windowBackgroundColor)
            #endif

            if initialCloudKitImportTimedOut, hasNoICloudAccount {
                noICloudView
            } else if initialCloudKitImportTimedOut {
                VStack(spacing: 12) {
                    Image(systemName: "icloud.slash")
                        .font(.system(size: 28))
                    Text("iCloud-Daten werden noch vorbereitet")
                        .font(.headline)
                    Text("Die App wartet auf den sicheren Import deiner bestehenden Daten. Es wurde noch nichts überschrieben.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 360)
                    Button("Erneut versuchen") {
                        Task { @MainActor in
                            await retryInitialCloudKitImport()
                        }
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Ohne iCloud-Daten fortfahren") {
                        showingContinueWithoutImportConfirmation = true
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                }
                .padding()
                .confirmationDialog(
                    "Ohne iCloud-Daten fortfahren?",
                    isPresented: $showingContinueWithoutImportConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("Trotzdem fortfahren") {
                        Task { @MainActor in
                            await continueWithoutInitialImport()
                        }
                    }
                    Button("Abbrechen", role: .cancel) {}
                } message: {
                    Text("Bestehende Daten erscheinen erst, wenn iCloud sie liefert (zum Beispiel nach freiem iCloud-Speicher oder Internetverbindung). Was du jetzt neu anlegst, kann dann doppelt vorhanden sein. Es wird nichts gelöscht.")
                }
            } else {
                ProgressView()
                    .controlSize(.regular)
            }
        }
        .ignoresSafeArea()
        .task(id: initialCloudKitImportTimedOut) {
            guard initialCloudKitImportTimedOut, cloudKitSyncMonitor.isCloudKitEnabled else { return }
            let status = try? await CKContainer(identifier: CloudKitSharedAreaService.containerIdentifier)
                .accountStatus()
            hasNoICloudAccount = status == .noAccount
        }
    }

    /// Without an iCloud account there is nothing to wait for, but someone who
    /// used the app before should sign in first.
    private var noICloudView: some View {
        VStack(spacing: 14) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 28))
            Text("Du bist nicht bei iCloud angemeldet")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Du kannst trotzdem loslegen; deine Daten bleiben dann auf diesem Gerät. Hast du Elyra Budget schon genutzt, melde dich zuerst in den Einstellungen bei iCloud an.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)
            Button("Neu anfangen") {
                Task { @MainActor in
                    await continueWithoutInitialImport()
                }
            }
            .buttonStyle(.borderedProminent)
            Button("Erneut versuchen") {
                Task { @MainActor in
                    await retryInitialCloudKitImport()
                }
            }
            .buttonStyle(.bordered)
        }
        .padding()
    }

    @MainActor
    func retryInitialCloudKitImport() async {
        guard cloudKitSyncMonitor.isCloudKitEnabled,
              UserDefaults.standard.bool(forKey: "elyraBudget.awaitingInitialCloudKitImport"),
              !cloudKitBootstrapCompleted else { return }

        initialCloudKitImportTimedOut = false
        guard await cloudKitSyncMonitor.waitForInitialImport() else {
            initialCloudKitImportTimedOut = true
            return
        }

        await completeInitialCloudKitBootstrap()
        await importPendingCloudKitShareIfNeeded()
        await runPostBootstrapStartupWork()
    }

    /// Escape hatch for users whose first iCloud import never completes
    /// (no iCloud account, full storage, offline). Nothing is deleted and no
    /// default group is created automatically; the regular onboarding creates
    /// the first area when the store is empty.
    @MainActor
    func continueWithoutInitialImport() async {
        ensureAtLeastOneActiveBudgetGroup()
        restoreSelectedBudgetGroup()
        cloudKitBootstrapCompleted = true
        UserDefaults.standard.set(
            false,
            forKey: "elyraBudget.awaitingInitialCloudKitImport"
        )
        initialCloudKitImportTimedOut = false
        hasCompletedInitialStartup = true
        presentOnboardingIfNeeded()
        scheduleMonthlyBudgetPromptIfNeeded()

        await proAccess.refreshEntitlement()
        await importPendingCloudKitShareIfNeeded()
        await runPostBootstrapStartupWork()
    }

    @MainActor
    func runPostBootstrapStartupWork() async {
        removeDuplicateRecords()
        migrateBudgetStatusThresholds()
        do {
            try BudgetGroupMigration.useBrandColorForPersonalArea(in: modelContext)
        } catch {
            AppLogger.persistence.error("Farbe von Persönlich nicht übernommen: \(error)")
        }
        migrateLocalReceiptsToSyncableData()
        if cloudKitSyncMonitor.isCloudKitEnabled {
            await CloudKitSharedAreaService.shared.registerChangeSubscriptionsIfNeeded()
        }
        await pullSharedAreasIfNeeded()
        registerAppLaunchIfNeeded()
        applyQuieterNotificationDefaultsIfNeeded()
        processAutomaticSavingsGoals()
        processAutomaticFixedCosts()
        processRoundUps()
        rescheduleAppNotifications()
    }

    @MainActor
    func completeInitialCloudKitBootstrap() async {
        await ensureDefaultBudgetGroupAfterCloudKitSync()
        ensureAtLeastOneActiveBudgetGroup()
        restoreSelectedBudgetGroup()
        cloudKitBootstrapCompleted = true
        UserDefaults.standard.set(
            false,
            forKey: "elyraBudget.awaitingInitialCloudKitImport"
        )
        hasCompletedInitialStartup = true
        initialCloudKitImportTimedOut = false
    }

    /// The page about the switch comes before "What's new", so the two do not
    /// open at the same time on the first launch of a new version.
    var switchPageComesFirst: Bool {
        #if ACCOUNT
        SwitchPagePresentation.shared.isActive
            || (SwitchPagePresentation.isDue(introSeen: switchIntroSeen, reminderSeen: switchReminderSeen)
                && !(transactions.isEmpty && fixedCosts.isEmpty && savingsGoals.isEmpty && budgets.isEmpty))
        #else
        false
        #endif
    }

    func registerAppLaunchIfNeeded() {
        guard !showsOnboardingPreview, !hasCountedCurrentLaunch else { return }
        hasCountedCurrentLaunch = true
        appLaunchCount += 1

        askForReviewIfUseful()
    }

    func askForReviewIfUseful() {
        let defaults = UserDefaults.standard
        if defaults.double(forKey: ReviewPrompt.firstSeenKey) == 0 {
            defaults.set(Date.now.timeIntervalSince1970, forKey: ReviewPrompt.firstSeenKey)
        }
        guard ReviewPrompt.shouldAsk(
            launches: appLaunchCount,
            transactions: transactions.count,
            firstSeen: defaults.double(forKey: ReviewPrompt.firstSeenKey),
            lastAsked: defaults.double(forKey: ReviewPrompt.lastAskedKey)
        ) else { return }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            // Never on top of another question.
            guard !showingOnboarding,
                  !WhatsNew.shouldShow(
                      seenVersion: defaults.string(forKey: WhatsNew.seenKey) ?? "",
                      isSetUp: true
                  ),
                  !showingReturningUserOnboardingPrompt,
                  !showingMonthlyBudgetPrompt,
                  scenePhase == .active else { return }
            defaults.set(Date.now.timeIntervalSince1970, forKey: ReviewPrompt.lastAskedKey)
            requestReview()
        }
    }
}
