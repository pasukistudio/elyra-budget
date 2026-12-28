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
    /// Was die Uhr-App zeigt: wartende Ausgaben sind schon abgezogen.
    var displayed: WatchSnapshot? { snapshot?.applying(queue.pending).showing(areaID: selectedAreaID) }
    /// Das Telefon schickt einen Stand, den diese Uhr-App noch nicht kennt.
    var needsAppUpdate = false
    /// Ausgaben, die das Telefon noch nicht bestätigt hat.
    private(set) var queue = WatchExpenseQueue()
    /// Die Komplikation „Ausgabe“ hat die App geöffnet.
    var wantsCapture = false

    override init() {
        super.init()
        selectedAreaID = UserDefaults.standard.string(forKey: Self.areaKey).flatMap(UUID.init)
        if let data = UserDefaults.standard.data(forKey: Self.queueKey),
           let stored = try? WatchExpenseQueue.decode(from: data) {
            queue = stored
        }
        if let data = UserDefaults.standard.data(forKey: Self.storedKey) {
            snapshot = try? WatchMessage.snapshot(fromData: data)
            publishToComplication()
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
        shared.savePending(queue.pending)
        // Die Auswahl am Zifferblatt listet die Bereiche mit Namen.
        if before != snapshot.areas.map({ [$0.id.uuidString, $0.name] }) {
            WidgetCenter.shared.invalidateConfigurationRecommendations()
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Ausgabe erfassen

    /// Legt die Ausgabe in die Warteschlange. Gesendet wird erst nach dem
    /// Rückgängig-Fenster (10 Sekunden).
    func book(
        amount: Decimal, budget: WatchSnapshot.BudgetLine?, areaID: UUID?, currencyCode: String
    ) -> WatchExpenseRequest? {
        guard snapshot?.hasPro == true else { return nil }
        let request = WatchExpenseRequest(
            amount: amount, budgetID: budget?.id, areaID: areaID,
            title: "", createdAt: Date()
        )
        guard request.isValid else { return nil }
        queue.enqueue(request, budgetName: budget?.name, currencyCode: currencyCode)
        if let budget {
            UserDefaults.standard.set(budget.id.uuidString, forKey: Self.lastBudgetKey(areaID))
        }
        saveQueue()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.sendDelay))
            flush()
        }
        return request
    }

    /// Nimmt die Ausgabe zurück, solange sie noch auf der Uhr liegt.
    func undo(_ request: WatchExpenseRequest) -> Bool {
        guard queue.undo(request.id, now: Date()) else { return false }
        saveQueue()
        return true
    }

    /// Kurz nach dem Rückgängig-Fenster.
    private static let sendDelay = WatchExpenseQueue.undoWindow + WatchExpenseQueue.undoGrace + 0.5

    /// „Erneut senden“ für eine nicht zugestellte Ausgabe.
    func resend(_ id: UUID) {
        cancelTransfers(id)
        queue.retry(id, now: Date())
        saveQueue()
        flush(replacing: id)
    }

    /// „Verwerfen“: auch was noch im System liegt, soll nicht mehr ankommen.
    func discard(_ id: UUID) {
        cancelTransfers(id)
        queue.discard(id)
        saveQueue()
    }

    private func cancelTransfers(_ id: UUID) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        for transfer in WCSession.default.outstandingUserInfoTransfers
        where WatchMessage.expense(from: transfer.userInfo)?.id == id {
            transfer.cancel()
        }
    }

    /// Das zuletzt benutzte Budget eines Bereichs, für die Auswahl.
    func lastBudgetID(areaID: UUID?) -> UUID? {
        UserDefaults.standard.string(forKey: Self.lastBudgetKey(areaID)).flatMap(UUID.init)
    }

    private static func lastBudgetKey(_ areaID: UUID?) -> String {
        "watch.lastBudget.\(areaID?.uuidString ?? "")"
    }

    func dismissRejected(_ id: UUID) {
        queue.dismissRejected(id)
        saveQueue()
    }

    /// Die App geht in den Hintergrund: so lange wach bleiben, bis das
    /// Rückgängig-Fenster zu ist, und dann senden.
    func sendAfterUndoWindow() {
        guard !queue.unsent.isEmpty else { return }
        let newest = queue.unsent.map(\.createdAt).max() ?? Date()
        let wait = max(Self.sendDelay - Date().timeIntervalSince(newest), 0)
        Self.keepAwake(for: wait) { [weak self] expired in
            // Läuft die Zeit nicht, gilt: lieber sofort senden als liegen lassen.
            self?.flush(all: expired)
        }
    }

    nonisolated private static func keepAwake(
        for seconds: TimeInterval, then send: @escaping @MainActor @Sendable (_ expired: Bool) -> Void
    ) {
        let done = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "watch.expense") { expired in
            Task { @MainActor in
                if !expired { try? await Task.sleep(for: .seconds(seconds)) }
                send(expired)
                done.signal()
            }
            if !expired { done.wait() }
        }
    }

    /// Schickt alles, was das Rückgängig-Fenster hinter sich hat, ans Telefon.
    /// Was ohne Antwort ist, geht in wachsenden Abständen noch einmal raus
    /// (das Telefon erkennt die UUID).
    func flush(all: Bool = false, replacing: UUID? = nil) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        // Was noch in der Warteschlange des Systems liegt, nicht doppelt senden.
        var outstanding = Set(WCSession.default.outstandingUserInfoTransfers.compactMap {
            WatchMessage.expense(from: $0.userInfo)?.id
        })
        // Gerade abgebrochen, um sie neu zu schicken.
        if let replacing { outstanding.remove(replacing) }
        let retries = queue.dueForRetry(now: now)
        let due = all ? queue.unsent : queue.dueForSending(now: now)
        for request in due + retries where !outstanding.contains(request.id) {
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
        }, errorHandler: { [weak self] _ in
            guard let id = WatchMessage.expense(from: info)?.id,
                  let data = info[WatchMessage.expenseKey] as? Data else { return }
            // Inzwischen verworfen: dann nicht doch noch übertragen.
            Task { @MainActor in
                guard self?.queue.entries.contains(where: { $0.id == id }) == true else { return }
                WCSession.default.transferUserInfo([WatchMessage.expenseKey: data])
            }
        })
    }

    @MainActor
    private func handle(_ reply: WatchExpenseReply) {
        queue.apply(reply)
        // Der Stand mit der Buchung kann schon vor der Antwort da sein.
        if let snapshot {
            queue.confirm(snapshot.bookedExpenseIDs, generatedAt: snapshot.generatedAt)
        }
        saveQueue()
    }

    private func persistQueue() {
        if let data = try? queue.jsonData() {
            UserDefaults.standard.set(data, forKey: Self.queueKey)
        }
    }

    private func saveQueue() {
        persistQueue()
        let shared = WatchSharedStore()
        if shared.loadPending() != queue.pending {
            shared.savePending(queue.pending)
            WidgetCenter.shared.reloadAllTimelines()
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
            let received = try WatchMessage.snapshot(fromData: data)
            snapshot = received
            needsAppUpdate = false
            UserDefaults.standard.set(data, forKey: Self.storedKey)
            if let selectedAreaID {
                if received.dropsSelection(selectedAreaID) {
                    storeSelection(nil)
                } else if let area = received.areas.first(where: { $0.matches(selectedAreaID) }),
                          area.id != selectedAreaID {
                    storeSelection(area.id)
                }
            }
            // Stand und Abzug zusammen an die Komplikation, sonst springt
            // der Betrag kurz zurück.
            if queue.confirm(received.bookedExpenseIDs, generatedAt: received.generatedAt) {
                persistQueue()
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
