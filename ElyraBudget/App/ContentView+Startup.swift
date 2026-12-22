import Foundation
import StoreKit
import SwiftData
import SwiftUI
import os

// Start and bootstrap flow, including the start view.
extension ContentView {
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
        let chosen = AreaSelection.resolve(
            selected: selectedBudgetGroup,
            among: budgetGroups,
            persistedID: persistedSelectedBudgetGroupID
        )
        // The saved group may have been deleted or archived on another device.
        if !persistedSelectedBudgetGroupID.isEmpty,
           !budgetGroups.contains(where: { $0.id.uuidString == persistedSelectedBudgetGroupID }) {
            persistedSelectedBudgetGroupID = ""
        }
        if chosen?.persistentModelID != selectedBudgetGroup?.persistentModelID {
            selectedBudgetGroup = chosen
        }
    }

    func presentOnboardingIfNeeded() {
        guard !ProcessInfo.processInfo.arguments.contains("-ui-testing-skip-onboarding") else {
            return
        }
        // The name is optional; the saved profile shows the onboarding ran.
        guard userSettings.isEmpty else { return }
        // Data fetched from the account is already set up.
        if UserDefaults.standard.bool(forKey: SwitchMemory.restoredKey) { return }
        showingOnboarding = true
    }

    func scheduleMonthlyBudgetPromptIfNeeded() {
        guard !showingOnboarding,
              !showingReturningUserOnboardingPrompt,
              // It could not open over a payment's editor; asks next time.
              !PaymentInbox.shared.isBusy,
              !InvitationInbox.shared.isBusy,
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

    func shouldOfferOnboardingAgain(isFreshLocalInstall: Bool) -> Bool {
        !ProcessInfo.processInfo.arguments.contains("-ui-testing-skip-onboarding")
            && isFreshLocalInstall
            && !userSettings.isEmpty
    }

    var startupView: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)

            ProgressView()
                .controlSize(.regular)
        }
        .ignoresSafeArea()
    }

    @MainActor
    func runPostBootstrapStartupWork() async {
        removeDuplicateRecords()
        migrateBudgetStatusThresholds()
        do {
            try BudgetGroupMigration.assignOwnCurrencyToAreas(in: modelContext)
        } catch {
            AppLogger.persistence.error("Währung der Bereiche nicht übernommen: \(error)")
        }
        do {
            try BudgetGroupMigration.useBrandColorForPersonalArea(in: modelContext)
        } catch {
            AppLogger.persistence.error("Farbe von Persönlich nicht übernommen: \(error)")
        }
        migrateLocalReceiptsToSyncableData()
        registerAppLaunchIfNeeded()
        applyQuieterNotificationDefaultsIfNeeded()
        processAutomaticSavingsGoals()
        processAutomaticFixedCosts()
        processRoundUps()
        rescheduleAppNotifications()
    }

    /// First start of a new install: the data lives on the device only, so
    /// there is nothing to wait for.
    @MainActor
    func completeInitialBootstrap() {
        if let groups = try? modelContext.fetch(FetchDescriptor<BudgetGroup>()), !groups.isEmpty {
            ensureDefaultBudgetGroup()
        }
        ensureAtLeastOneActiveBudgetGroup()
        restoreSelectedBudgetGroup()
        bootstrapCompleted = true
        hasCompletedInitialStartup = true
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
