import Foundation
import OSLog
import SwiftData
import WatchConnectivity

/// Weg zur Uhr. Hinter einem Protokoll, damit sich die Regeln des Dienstes
/// ohne gekoppelte Uhr testen lassen.
@MainActor
protocol WatchSessionTransport: AnyObject {
    /// Wird gerufen, wenn die Sitzung bereit ist oder die Uhr nach dem Stand fragt.
    var onNeedsSnapshot: (() -> Void)? { get set }
    /// Wird gerufen, wenn die Uhr eine Ausgabe schickt.
    /// Das zweite Argument beantwortet eine Nachricht der Uhr direkt (wenn sie so kam).
    var onExpense: ((WatchExpenseRequest, @escaping (WatchExpenseReply) -> Void) -> Void)? { get set }
    func start()
    /// Eine Uhr ist gekoppelt, die App darauf installiert und die Sitzung aktiv.
    var canSend: Bool { get }
    func send(context: [String: Any]) throws
    /// Antwort auf eine Ausgabe der Uhr (garantierte Zustellung).
    func send(reply: [String: Any])
}

/// Schickt den aktuellen Stand an die Uhr, aber nur, wenn er sich geändert
/// hat. Das Telefon rechnet, die Uhr zeigt.
@MainActor
final class WatchSyncService {
    private let transport: WatchSessionTransport
    private var latest: WatchSnapshot?
    private var lastSent: WatchSnapshot?

    init(transport: WatchSessionTransport) {
        self.transport = transport
    }

    /// Neuer Stand vom Telefon. Gleiche Werte gehen kein zweites Mal raus.
    /// With `force` it goes out even when nothing changed, and only once.
    func push(_ snapshot: WatchSnapshot, force: Bool = false) {
        latest = snapshot
        if !force, let lastSent, Self.isSameContent(lastSent, snapshot) { return }
        send(snapshot)
    }

    /// Die Sitzung ist jetzt bereit, oder die Uhr fragt nach: den letzten
    /// Stand auf jeden Fall senden.
    func resend() {
        guard let latest else { return }
        send(latest)
    }

    private func send(_ snapshot: WatchSnapshot) {
        guard transport.canSend else { return }
        do {
            try transport.send(context: try WatchMessage.context(for: snapshot))
            lastSent = snapshot
        } catch {
            AppLogger.persistence.error("Uhr: Stand nicht gesendet: \(error.localizedDescription)")
        }
    }

    /// Gleich, bis auf den Zeitstempel.
    static func isSameContent(_ lhs: WatchSnapshot, _ rhs: WatchSnapshot) -> Bool {
        var other = rhs
        other.generatedAt = lhs.generatedAt
        return lhs == other
    }
}

// MARK: - Stand aus der Datenbank

extension WatchSyncService {
    /// Baut den Schnappschuss aus dem Speicher des Telefons. Der Bereich ist
    /// der, den die Hauptansicht gewählt hat (`persistedAreaID`).
    static func makeSnapshot(
        context: ModelContext,
        hasPro: Bool,
        persistedAreaID: String,
        renamed: RenamedIDs = .standard,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) throws -> WatchSnapshot {
        let settings = try context.fetch(FetchDescriptor<UserSettings>()).first
        let ownCurrency = settings?.currencyRawValue ?? AppCurrency.eur.rawValue
        guard hasPro else {
            return .locked(currencyCode: ownCurrency, generatedAt: now)
        }

        let areas = try context.fetch(FetchDescriptor<BudgetGroup>(
            predicate: #Predicate { !$0.isArchived },
            sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)]
        ))
        let budgets = try context.fetch(FetchDescriptor<Budget>())
        let transactions = try context.fetch(FetchDescriptor<Transaction>())
        let fixedCosts = try context.fetch(FetchDescriptor<FixedCost>())
        let savingsGoals = try context.fetch(FetchDescriptor<SavingsGoal>())
        let area = AreaSelection.resolve(selected: nil, among: areas, persistedID: persistedAreaID)

        func build(_ area: BudgetGroup?) -> WatchSnapshot {
            // Everything in an area is in its currency.
            let currency = area?.currencyRawValue ?? ownCurrency
            return WatchSnapshotBuilder.build(
                area: area,
                areas: areas,
                budgets: budgets,
                transactions: transactions,
                fixedCosts: fixedCosts,
                savingsGoals: savingsGoals,
                currencyCode: currency,
                greenThreshold: area?.greenBudgetThreshold ?? settings?.greenBudgetThreshold ?? 70,
                orangeThreshold: area?.orangeBudgetThreshold ?? settings?.orangeBudgetThreshold ?? 100,
                month: now,
                now: now,
                calendar: calendar
            )
        }

        // The chosen area is one of them: built once, not twice.
        let built = areas.map { ($0, build($0)) }
        var snapshot = built.first { $0.0.id == area?.id }?.1 ?? build(area)
        snapshot.areas = built.map { group, own in
            WatchSnapshot.Area(
                id: group.id, name: group.name, limit: own.limit, spent: own.spent,
                remaining: own.remaining, status: own.status, budgets: own.budgets,
                currencyCode: group.currencyRawValue,
                iconName: group.iconName, colorHex: group.iconColorHex,
                freeForDays: own.freeForDays,
                greenPercent: own.greenPercent, orangePercent: own.orangePercent,
                formerIDs: renamed.former(of: group.id).nilIfEmpty
            )
        }
        return snapshot.fitting()
    }
}

// MARK: - WatchConnectivity

/// Die echte Sitzung zur Uhr.
@MainActor
final class WCSessionTransport: NSObject, WatchSessionTransport, WCSessionDelegate {
    var onNeedsSnapshot: (() -> Void)?
    var onExpense: ((WatchExpenseRequest, @escaping (WatchExpenseReply) -> Void) -> Void)?

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

    func start() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    var canSend: Bool {
        guard let session else { return false }
        #if targetEnvironment(simulator)
        // Im Simulator meldet die Kopplung die Uhr-App oft nicht als
        // installiert, auch wenn sie läuft.
        return session.activationState == .activated
        #else
        return session.activationState == .activated
            && session.isPaired
            && session.isWatchAppInstalled
        #endif
    }

    func send(context: [String: Any]) throws {
        try session?.updateApplicationContext(context)
    }

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.onNeedsSnapshot?() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.onNeedsSnapshot?() }
    }

    func send(reply: [String: Any]) {
        session?.transferUserInfo(reply)
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let request = WatchMessage.expense(from: userInfo) else { return }
        Task { @MainActor in self.onExpense?(request) { _ in } }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        if let request = WatchMessage.expense(from: message) {
            nonisolated(unsafe) let answer = replyHandler
            Task { @MainActor in
                self.onExpense?(request) { reply in
                    answer((try? WatchMessage.userInfo(for: reply)) ?? [:])
                }
            }
            return
        }
        if message[WatchMessage.requestKey] as? String == WatchMessage.requestSnapshot {
            Task { @MainActor in self.onNeedsSnapshot?() }
        }
        replyHandler([:])
    }
}

private extension Array {
    var nilIfEmpty: Self? { isEmpty ? nil : self }
}
