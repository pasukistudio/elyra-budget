import AppKit
import Foundation
import SwiftData

/// Der Abgleich der Mac-App. Auf iOS hängt er an der Oberfläche; hier muss er
/// auch ohne Fenster weiterlaufen, sonst zeigt die Menüleiste alte Stände und
/// überschreibt beim Buchen neuere.
@MainActor
final class MacBackgroundSync {
    static let shared = MacBackgroundSync()

    private var task: Task<Void, Never>?

    func start(_ context: ModelContext) {
        guard task == nil else { return }
        task = Task { await run(context) }
    }

    private func run(_ context: ModelContext) async {
        let (signals, signal) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        // An- und Abmelden.
        let account = Task {
            for await _ in BackendClient.shared.auth.authStateChanges { signal.yield() }
        }
        // Der Schalter für den automatischen Abgleich.
        let settings = Task {
            for await _ in NotificationCenter.default.notifications(named: UserDefaults.didChangeNotification).map({ _ in () }) {
                signal.yield()
            }
        }
        defer {
            account.cancel()
            settings.cancel()
        }

        var active: Task<Void, Never>?
        var running = ""
        signal.yield()
        for await _ in signals {
            // Die gespeicherte Anmeldung zählt: offline ist nicht abgemeldet.
            let user = BackendClient.shared.auth.currentSession?.user.id
            let mode = LiveSyncMode.of(
                automatic: UserDefaults.standard.bool(forKey: SyncCoordinator.automaticKey),
                active: true,
                signedIn: user != nil
            )
            let key = "\(mode)-\(user?.uuidString ?? "-")"
            guard key != running else { continue }
            running = key
            active?.cancel()
            active = Task { await Self.work(mode, context: context) }
        }
        active?.cancel()
    }

    private static func work(_ mode: LiveSyncMode, context: ModelContext) async {
        switch mode {
        case .live:
            await LiveSync(context: context).run()
        case .noteOnly:
            for await _ in NotificationCenter.default.notifications(named: ModelContext.didSave).map({ _ in () }) {
                try? await Task.sleep(for: .milliseconds(800))
                if Task.isCancelled { return }
                SyncCoordinator.shared.noteChanges(context)
            }
        case .off:
            return
        }
    }
}
