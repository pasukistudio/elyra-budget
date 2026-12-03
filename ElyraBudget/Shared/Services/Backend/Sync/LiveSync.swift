#if ACCOUNT
import Foundation
import Supabase
import SwiftData
import SwiftUI
import os

/// Keeps the app close to real time while it is open: syncs shortly after a
/// local save, when the server reports a change, and as a fallback in a slow
/// interval.
@MainActor
struct LiveSync {
    private static let settleDelay = Duration.milliseconds(800)
    /// Covers missed notifications and a database without live updates.
    private static let fallbackInterval = Duration.seconds(15)

    let context: ModelContext

    /// Runs until the calling task is cancelled.
    func run() async {
        let (signals, signal) = AsyncStream.makeStream(
            of: Void.self,
            bufferingPolicy: .bufferingNewest(1)
        )

        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                for await _ in NotificationCenter.default.notifications(named: ModelContext.didSave).map({ _ in () }) {
                    signal.yield()
                }
            }
            group.addTask { @MainActor in
                await listenForServerChanges { signal.yield() }
            }
            group.addTask {
                while !Task.isCancelled {
                    signal.yield()
                    try? await Task.sleep(for: Self.fallbackInterval)
                }
            }
            group.addTask { @MainActor in
                for await _ in signals {
                    // Several changes in a row become one sync.
                    try? await Task.sleep(for: Self.settleDelay)
                    if Task.isCancelled { return }
                    await SyncCoordinator.shared.sync(context)
                }
            }
        }
    }

    private func listenForServerChanges(_ changed: @escaping () -> Void) async {
        let client = BackendClient.shared
        let channel = client.channel("sync-\(UUID().uuidString)")
        // Row level security limits this to the own households.
        let changes = channel.postgresChange(AnyAction.self, schema: "public")
        do {
            try await channel.subscribeWithError()
            for await _ in changes {
                changed()
            }
        } catch {
            AppLogger.persistence.error("Live-Abgleich nicht verfügbar: \(error.localizedDescription)")
        }
        await client.removeChannel(channel)
    }
}

private struct BackendSyncModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SyncCoordinator.automaticKey) private var automatic = false

    func body(content: Content) -> some View {
        content
            .task(id: "\(automatic)-\(scenePhase == .active)") {
                guard automatic, scenePhase == .active,
                      !SyncCoordinator.shared.waitsForRestart,
                      (try? await BackendClient.shared.auth.session) != nil else { return }
                await LiveSync(context: modelContext).run()
            }
            .onChange(of: scenePhase) { _, phase in
                // One last upload when the app is left.
                if phase == .background {
                    Task { await SyncCoordinator.shared.syncAutomatically(modelContext) }
                }
            }
    }
}

extension View {
    func backendSync() -> some View { modifier(BackendSyncModifier()) }
}
#endif
