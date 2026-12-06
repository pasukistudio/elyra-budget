import Foundation
import Observation
import WatchConnectivity

/// Hält den letzten Stand vom Telefon. Er bleibt gespeichert, damit die Uhr
/// auch ohne Telefon in der Nähe etwas zeigt („Stand vor 2 Std.").
@Observable
final class WatchStore: NSObject, WCSessionDelegate {
    private static let storedKey = "watch.lastSnapshot"

    var snapshot: WatchSnapshot?
    /// Das Telefon schickt einen Stand, den diese Uhr-App noch nicht kennt.
    var needsAppUpdate = false

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.storedKey) {
            snapshot = try? WatchMessage.snapshotFromStored(data)
        }
    }

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    /// Fragt das Telefon nach dem aktuellen Stand, wenn es erreichbar ist.
    func requestRefresh() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(
            [WatchMessage.requestKey: WatchMessage.requestSnapshot],
            replyHandler: { _ in }, errorHandler: { _ in }
        )
    }

    @MainActor
    func apply(data: Data) {
        do {
            let received = try WatchMessage.snapshotFromStored(data)
            snapshot = received
            needsAppUpdate = false
            UserDefaults.standard.set(data, forKey: Self.storedKey)
        } catch WatchMessage.DecodingFailure.unsupportedVersion {
            needsAppUpdate = true
        } catch {
            // Beschädigter Stand: den letzten guten behalten.
        }
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        let data = session.receivedApplicationContext[WatchMessage.snapshotKey] as? Data
        Task { @MainActor in
            if let data { self.apply(data: data) }
            self.requestRefresh()
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveApplicationContext applicationContext: [String: Any]
    ) {
        guard let data = applicationContext[WatchMessage.snapshotKey] as? Data else { return }
        Task { @MainActor in self.apply(data: data) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in self.requestRefresh() }
    }
}

extension WatchMessage {
    static func snapshotFromStored(_ data: Data) throws -> WatchSnapshot {
        try snapshot(fromData: data)
    }
}
