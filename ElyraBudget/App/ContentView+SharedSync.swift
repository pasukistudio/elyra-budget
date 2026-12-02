import CloudKit
import Foundation
import StoreKit
import SwiftData
import SwiftUI
import os

// Sync der geteilten Bereiche: Schleife, Szenenwechsel, CloudKit-Einladungen.
extension ContentView {
    @MainActor
    func runSharedAreaSyncLoop() async {
        guard scenePhase == .active else { return }

        // CloudKit sharing is synchronized while the app is open as well as
        // when it goes to the background, so edits do not remain only on one
        // device while the app is running.
        while !Task.isCancelled {
            await uploadSharedAreasIfNeeded()
            do {
                try await Task.sleep(for: .seconds(15))
            } catch {
                return
            }
        }
    }

    @MainActor
    func handleScenePhaseChange(_ newPhase: ScenePhase) {
        if newPhase == .background {
            #if os(iOS)
            // Without a background task iOS may suspend the app within
            // seconds and the final upload would be cut off.
            var taskID = UIBackgroundTaskIdentifier.invalid
            taskID = UIApplication.shared.beginBackgroundTask(withName: "shared-area-upload") {
                UIApplication.shared.endBackgroundTask(taskID)
                taskID = .invalid
            }
            Task {
                await uploadSharedAreasIfNeeded()
                if taskID != .invalid {
                    UIApplication.shared.endBackgroundTask(taskID)
                    taskID = .invalid
                }
            }
            #else
            Task { await uploadSharedAreasIfNeeded() }
            #endif
            return
        }
        guard newPhase == .active else { return }
        registerAppLaunchIfNeeded()
        Task {
            await proAccess.refreshEntitlement()
            if cloudKitSyncMonitor.isCloudKitEnabled,
               !cloudKitBootstrapCompleted,
               UserDefaults.standard.bool(forKey: "elyraBudget.awaitingInitialCloudKitImport") {
                await retryInitialCloudKitImport()
            }
            guard hasCompletedInitialStartup else { return }
            await importPendingCloudKitShareIfNeeded()
            await runPostBootstrapStartupWork()
            scheduleMonthlyBudgetPromptIfNeeded()
        }
    }

    @MainActor
    func handleCloudKitShareAccepted(_ notification: Notification) {
        Task {
            guard cloudKitSyncMonitor.isCloudKitEnabled else { return }
            while !Task.isCancelled && !hasCompletedInitialStartup {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled, hasCompletedInitialStartup else { return }
            await importPendingCloudKitShareIfNeeded()
            await ensureDefaultBudgetGroupAfterCloudKitSync()
            await pullSharedAreasIfNeeded()
            restoreSelectedBudgetGroup()
        }
    }

    @MainActor
    func importPendingCloudKitShareIfNeeded() async {
        guard cloudKitSyncMonitor.isCloudKitEnabled else { return }
        do {
            if let importedGroup = try await CloudKitSharedAreaService.shared.importPendingShare(
                modelContext: modelContext
            ) {
                selectedBudgetGroup = importedGroup
                persistedSelectedBudgetGroupID = importedGroup.id.uuidString
            }
        } catch {
            // A stale pending invitation must not prevent discovery of a
            // different, already accepted shared area.
            AppLogger.persistence.error("Ausstehende CloudKit-Einladung konnte nicht importiert werden: \(error.localizedDescription)")
        }

        do {
            let discoveredGroups = try await CloudKitSharedAreaService.shared
                .discoverAndImportSharedAreas(modelContext: modelContext)
            if let discoveredGroup = discoveredGroups.first {
                selectedBudgetGroup = discoveredGroup
                persistedSelectedBudgetGroupID = discoveredGroup.id.uuidString
            }
        } catch {
            AppLogger.persistence.error("Geteilte CloudKit-Bereiche konnten nicht entdeckt werden: \(error.localizedDescription)")
        }
    }

    @MainActor
    func pullSharedAreasIfNeeded() async {
        await syncSharedAreasIfNeeded()
    }

    @MainActor
    func syncSharedAreasIfNeeded() async {
        #if ACCOUNT
        // After the switch two syncs must not work on the same data.
        if SwitchStage.isICloudEnded() { return }
        #endif
        guard cloudKitSyncMonitor.isCloudKitEnabled,
              hasCompletedInitialStartup,
              cloudKitBootstrapCompleted else { return }
        if sharedSyncInProgress {
            sharedSyncRequestedWhileBusy = true
            return
        }
        sharedSyncInProgress = true
        defer {
            sharedSyncInProgress = false
            if sharedSyncRequestedWhileBusy {
                sharedSyncRequestedWhileBusy = false
                Task { await syncSharedAreasIfNeeded() }
            }
        }

        NotificationCenter.default.post(name: .elyraSharedSyncStarted, object: nil)
        var firstError: Error?
        var firstErrorMessage: String?
        for group in allBudgetGroups {
            do {
                try await CloudKitSharedAreaService.shared.pullSharedArea(
                    group: group,
                    modelContext: modelContext
                )
            } catch {
                if firstError == nil {
                    firstError = error
                    firstErrorMessage = CloudKitSharedAreaService.userMessage(
                        for: error,
                        groupID: group.id
                    )
                }
                if let cloudKitError = error as? CKError,
                   cloudKitError.code == .unknownItem || cloudKitError.code == .zoneNotFound {
                    // Keep the local shared-area metadata during transient
                    // not-found responses. Suppressing it here would turn a
                    // delayed CloudKit zone into a silently forked local copy.
                    if CloudKitSharedAreaService.noteSharedAreaUnavailable(groupID: group.id) {
                        CloudKitSharedAreaService.markSharedAreaUnavailable(groupID: group.id)
                    }
                }
                AppLogger.persistence.error("Geteilter Bereich konnte nicht aktualisiert werden: \(error.localizedDescription)")
            }
        }
        if let firstError {
            NotificationCenter.default.post(
                name: .elyraSharedSyncFailed,
                object: nil,
                userInfo: ["message": firstErrorMessage ?? firstError.localizedDescription]
            )
            if userSettings.first?.syncErrorNotificationsEnabled ?? true {
                UserDefaults.standard.set(true, forKey: "elyraBudget.syncFailureActive")
                await AppNotificationScheduler.scheduleSyncError(
                    message: firstErrorMessage ?? firstError.localizedDescription,
                    enabled: true
                )
            }
        } else {
            NotificationCenter.default.post(name: .elyraSharedSyncSucceeded, object: nil)
        }
    }

    @MainActor
    func uploadSharedAreasIfNeeded() async {
        await syncSharedAreasIfNeeded()
    }
}
