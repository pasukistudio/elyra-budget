import Foundation
import Observation
import WatchConnectivity
import WidgetKit

/// Hält den letzten Stand vom Telefon. Er bleibt gespeichert, damit die Uhr
/// auch ohne Telefon in der Nähe etwas zeigt („Stand vor 2 Std.").
@Observable
final class WatchStore: NSObject, WCSessionDelegate {
    private static let storedKey = "watch.lastSnapshot"
    private static let queueKey = "watch.expenseQueue"
    private static let areaKey = "watch.selectedAreaID"

    /// Der letzte Stand, wie ihn das Telefon geschickt hat.
    private(set) var snapshot: WatchSnapshot?
    /// Auf der Uhr gewählter Bereich; `nil`, solange nie gewählt wurde oder
    /// der Bereich verschwunden ist: dann gilt der des iPhones.
    private(set) var selectedAreaID: UUID?
    /// Was die Uhr-App zeigt.
    var displayed: WatchSnapshot? { snapshot?.showing(areaID: selectedAreaID) }
    /// Das Telefon schickt einen Stand, den diese Uhr-App noch nicht kennt.
    var needsAppUpdate = false
    /// Ausgaben, die das Telefon noch nicht bestätigt hat.
    private(set) var queue = WatchExpenseQueue()
    /// Die zuletzt erfasste Ausgabe, solange „Rückgängig" möglich ist.
    private(set) var lastBooked: WatchExpenseRequest?
    /// Das Telefon konnte eine Ausgabe nicht buchen.
    var showsRejection = false

    override init() {
        super.init()
        selectedAreaID = UserDefaults.standard.string(forKey: Self.areaKey).flatMap(UUID.init)
        if let data = UserDefaults.standard.data(forKey: Self.storedKey) {
            snapshot = try? WatchMessage.snapshotFromStored(data)
            publishToComplication()
        }
        if let data = UserDefaults.standard.data(forKey: Self.queueKey),
           let stored = try? WatchExpenseQueue.decode(from: data) {
            queue = stored
        }
    }

    // MARK: - Bereich wählen

    /// Geht auch ohne Telefon, der Stand enthält alle Bereiche.
    func selectArea(_ id: UUID) {
        storeSelection(id)
    }

    private func storeSelection(_ id: UUID?) {
        selectedAreaID = id
        UserDefaults.standard.set(id?.uuidString, forKey: Self.areaKey)
    }

    /// Die Komplikation liest den Stand des Telefons und lädt neu. Sie hat
    /// ihre eigene Bereichswahl, die der Uhr-App ändert sie nicht.
    private func publishToComplication() {
        guard let snapshot else { return }
        let shared = WatchSharedStore()
        let before = shared.load()?.areas.map { [$0.id.uuidString, $0.name] }
        shared.save(snapshot)
        // Die Auswahl am Zifferblatt listet die Bereiche mit Namen.
        if before != snapshot.areas.map({ [$0.id.uuidString, $0.name] }) {
            WidgetCenter.shared.invalidateConfigurationRecommendations()
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Ausgabe erfassen

    /// Legt die Ausgabe in die Warteschlange. Gesendet wird erst nach dem
    /// Rückgängig-Fenster (10 Sekunden).
    func book(amount: Decimal, budget: WatchSnapshot.BudgetLine?, areaID: UUID?) {
        guard snapshot?.hasPro == true else { return }
        let request = WatchExpenseRequest(
            amount: amount, budgetID: budget?.id, areaID: areaID,
            title: "", createdAt: Date()
        )
        guard request.isValid else { return }
        queue.enqueue(request)
        lastBooked = request
        saveQueue()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(WatchExpenseQueue.undoWindow + 0.5))
            if lastBooked?.id == request.id { lastBooked = nil }
            flush()
        }
    }

    func undoLastBooking() {
        guard let request = lastBooked else { return }
        if queue.undo(request.id, now: Date()) {
            lastBooked = nil
            saveQueue()
        }
    }

    /// Schickt alles, was das Rückgängig-Fenster hinter sich hat, ans Telefon.
    /// Was länger ohne Antwort ist, geht noch einmal raus (das Telefon
    /// erkennt die UUID).
    func flush() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        let resend = queue.awaitingReply(olderThan: 300, now: now)
        for request in queue.dueForSending(now: now) + resend {
            guard let info = try? WatchMessage.userInfo(for: request) else { continue }
            send(info)
            queue.markSent(request.id, at: now)
        }
        saveQueue()
    }

    /// Direkt, wenn das Telefon erreichbar ist (mit sofortiger Antwort),
    /// sonst als garantierte Übertragung im Hintergrund.
    private func send(_ info: [String: Any]) {
        let session = WCSession.default
        guard session.isReachable else {
            session.transferUserInfo(info)
            return
        }
        session.sendMessage(info, replyHandler: { [weak self] answer in
            guard let reply = WatchMessage.reply(from: answer) else { return }
            Task { @MainActor in self?.handle(reply) }
        }, errorHandler: { _ in
            WCSession.default.transferUserInfo(info)
        })
    }

    @MainActor
    private func handle(_ reply: WatchExpenseReply) {
        queue.apply(reply)
        if reply.outcome == .rejected { showsRejection = true }
        saveQueue()
    }

    private func saveQueue() {
        if let data = try? queue.jsonData() {
            UserDefaults.standard.set(data, forKey: Self.queueKey)
        }
    }

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    /// watchOS hat die App für das Telefon geweckt. Wartet, bis alles gelesen
    /// ist (höchstens zehn Sekunden), sonst schläft sie vorher wieder ein.
    @MainActor
    func receivePendingContent() async {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(500))
            if session.activationState == .activated, !session.hasContentPending { return }
        }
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
            if let selectedAreaID, received.dropsSelection(selectedAreaID) {
                storeSelection(nil)
            }
            publishToComplication()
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
            self.flush()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let reply = WatchMessage.reply(from: userInfo) else { return }
        Task { @MainActor in self.handle(reply) }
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

nonisolated extension WatchMessage {
    static func snapshotFromStored(_ data: Data) throws -> WatchSnapshot {
        try snapshot(fromData: data)
    }
}
