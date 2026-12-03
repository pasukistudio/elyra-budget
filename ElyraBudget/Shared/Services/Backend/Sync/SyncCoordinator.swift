#if ACCOUNT
import Foundation
import Observation
import Supabase
import SwiftData
import os
#if os(iOS)
import UIKit
#endif

/// Runs the sync, never twice at the same time.
@MainActor
@Observable
final class SyncCoordinator {
    static let shared = SyncCoordinator()
    /// Off by default while the sync is being built.
    static let automaticKey = "elyraBudget.debug.automaticSync"

    private(set) var isRunning = false
    private(set) var lastSummary: String?
    /// What the last run could not sync, in words for the account page.
    private(set) var problems: [String] = []
    private(set) var lostAreas: [SyncLostArea] = []
    private(set) var lastSuccess = UserDefaults.standard.object(forKey: SyncCoordinator.lastSuccessKey) as? Date
    private static let lastSuccessKey = "elyraBudget.sync.lastSuccess"
    private var runAgain = false

    var waitsForRestart: Bool {
        AppRuntimeConfiguration.waitsForRestart(
            switched: AppRuntimeConfiguration.isAccountSwitched,
            switchedAtLaunch: AppRuntimeConfiguration.accountSwitchedAtLaunch
        )
    }

    /// After the account is gone, nothing of its sync stays on screen.
    func forgetLastRun() {
        lastSummary = nil
        problems = []
        lostAreas = []
        lastSuccess = nil
        UserDefaults.standard.removeObject(forKey: Self.lastSuccessKey)
    }

    /// The area stays here as it is and is no longer synced or reported.
    func keepOnThisDevice(_ area: UUID) async throws {
        // A running sync would write its own memory back.
        while isRunning { try await Task.sleep(for: .milliseconds(200)) }
        let store = SyncStateStore(user: try await BackendClient.shared.auth.session.user.id)
        var state = store.load()
        state.households[SyncFormat.key(area)]?.detached = true
        try store.save(state)
        lostAreas.removeAll { $0.id == area }
    }

    /// The caller removed the local copy.
    func dropLostArea(_ area: UUID) {
        lostAreas.removeAll { $0.id == area }
    }

    func syncAutomatically(_ context: ModelContext) async {
        guard UserDefaults.standard.bool(forKey: Self.automaticKey),
              !waitsForRestart,
              (try? await BackendClient.shared.auth.session) != nil else { return }
        #if os(iOS)
        // Leaving the app must not cut off the last upload.
        let task = UIApplication.shared.beginBackgroundTask(withName: "backend-sync")
        defer { UIApplication.shared.endBackgroundTask(task) }
        #endif
        await sync(context)
    }

    /// Runs `operation` while no sync does, and keeps one from starting.
    func exclusively(_ operation: () async throws -> Void) async throws {
        while isRunning { try await Task.sleep(for: .milliseconds(200)) }
        isRunning = true
        defer {
            isRunning = false
            // The next trigger catches up.
            runAgain = false
        }
        try await operation()
    }

    func sync(_ context: ModelContext) async {
        if isRunning {
            runAgain = true
            return
        }
        isRunning = true
        defer { isRunning = false }
        repeat {
            runAgain = false
            do {
                let user = try await BackendClient.shared.auth.session.user.id
                let store = SyncStateStore(user: user)
                try context.save()
                // Another account than before: the person decides first.
                if AccountTakeover.holdsSync(user: user, context: context) { return }
                // Left over from the time iCloud ran beside the account.
                try DuplicateRecordCleaner.run(in: context)
                let report = try await SyncEngine(
                    context: context,
                    backend: SupabaseSyncBackend(),
                    loadState: store.load,
                    saveState: store.save
                ).sync()
                lastSuccess = .now
                UserDefaults.standard.set(lastSuccess, forKey: Self.lastSuccessKey)
                problems = (report.skippedReceipts > 0
                    ? ["\(report.skippedReceipts) Belege sind zu groß oder der Speicher ist voll."]
                    : []) + report.problems
                lostAreas = report.lostAreas
                let time = Date.now.formatted(date: .omitted, time: .standard)
                lastSummary = (["\(time): hochgeladen \(report.uploaded), gelöscht \(report.deletedRemotely), empfangen \(report.received)"]
                    + (report.skippedReceipts > 0 ? ["Nicht abgeglichen (zu groß oder Speicher voll): \(report.skippedReceipts) Belege"] : [])
                    + report.problems
                    + report.lostAreas.map { "„\($0.name)“ ist nicht mehr im Konto." })
                    .joined(separator: "\n")
            } catch {
                AppLogger.persistence.error("Abgleich fehlgeschlagen: \(error.localizedDescription)")
                lastSummary = "Abgleich fehlgeschlagen: \(ServerMessage.german(error))"
                problems = ["Der Abgleich ist fehlgeschlagen. Prüfe deine Internetverbindung."]
            }
        } while runAgain
    }
}
#endif
