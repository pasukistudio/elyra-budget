#if DEBUG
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
    private var runAgain = false

    var waitsForRestart: Bool {
        AppRuntimeConfiguration.waitsForRestart(
            switched: AppRuntimeConfiguration.isAccountSwitched,
            switchedAtLaunch: AppRuntimeConfiguration.accountSwitchedAtLaunch
        )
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
                // Left over from the time iCloud ran beside the account.
                try DuplicateRecordCleaner.run(in: context)
                let report = try await SyncEngine(
                    context: context,
                    backend: SupabaseSyncBackend(),
                    loadState: store.load,
                    saveState: store.save
                ).sync()
                let time = Date.now.formatted(date: .omitted, time: .standard)
                lastSummary = (["\(time): hochgeladen \(report.uploaded), gelöscht \(report.deletedRemotely), empfangen \(report.received)"]
                    + (report.skippedReceipts > 0 ? ["Nicht abgeglichen (zu groß oder Speicher voll): \(report.skippedReceipts) Belege"] : [])
                    + report.problems).joined(separator: "\n")
            } catch {
                AppLogger.persistence.error("Abgleich fehlgeschlagen: \(error.localizedDescription)")
                lastSummary = "Abgleich fehlgeschlagen: \(error.localizedDescription)"
            }
        } while runAgain
    }
}
#endif
