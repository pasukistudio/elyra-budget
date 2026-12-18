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

    /// Even without a signalled save, everything is looked at this often, as a
    /// net for changes that made no notice.
    private static let fullInterval: TimeInterval = 300

    let context: ModelContext

    /// What the next run has to look at. Only the main actor touches it.
    @MainActor
    final class Pending {
        var localChanges = true
        var lastFull = Date.distantPast

        /// Whether the next run looks at local changes too, and forgets them.
        func takeFull(now: Date = .now, interval: TimeInterval) -> Bool {
            let full = localChanges || now.timeIntervalSince(lastFull) >= interval
            localChanges = false
            if full { lastFull = now }
            return full
        }
    }

    /// Runs until the calling task is cancelled.
    func run() async {
        let (signals, signal) = AsyncStream.makeStream(
            of: Void.self,
            bufferingPolicy: .bufferingNewest(1)
        )

        let pending = Pending()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                for await _ in NotificationCenter.default.notifications(named: ModelContext.didSave).map({ _ in () }) {
                    pending.localChanges = true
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
                    let full = pending.takeFull(interval: Self.fullInterval)
                    await SyncCoordinator.shared.sync(context, localChanges: full)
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

/// What runs while the app is open.
enum LiveSyncMode: Equatable {
    /// Syncs after changes, on server notices and in an interval.
    case live
    /// The automatic sync is off: changes are only dated, so the conflict rule
    /// still knows when they were made once the person syncs by hand.
    case noteOnly
    case off

    /// Signed out, nothing runs: no sync, no live channel of an account that
    /// is gone.
    static func of(automatic: Bool, active: Bool, signedIn: Bool) -> LiveSyncMode {
        guard active, signedIn else { return .off }
        return automatic ? .live : .noteOnly
    }
}

private struct BackendSyncModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SyncCoordinator.automaticKey) private var automatic = false
    /// The signed-in account; a new one starts the live sync anew.
    @State private var user = BackendClient.shared.auth.currentSession?.user.id

    private var mode: LiveSyncMode {
        .of(
            automatic: automatic,
            active: scenePhase == .active,
            signedIn: user != nil
        )
    }

    func body(content: Content) -> some View {
        content
            .task {
                for await _ in BackendClient.shared.auth.authStateChanges {
                    // The stored sign-in counts: offline is not signed out.
                    user = BackendClient.shared.auth.currentSession?.user.id
                }
            }
            .task(id: "\(mode)-\(user?.uuidString ?? "-")") {
                switch mode {
                case .live:
                    await LiveSync(context: modelContext).run()
                case .noteOnly:
                    for await _ in NotificationCenter.default.notifications(named: ModelContext.didSave).map({ _ in () }) {
                        // Several saves in a row are dated once.
                        try? await Task.sleep(for: .milliseconds(800))
                        if Task.isCancelled { return }
                        SyncCoordinator.shared.noteChanges(modelContext)
                    }
                case .off:
                    return
                }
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
