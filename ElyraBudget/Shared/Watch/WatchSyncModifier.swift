import OSLog
import SwiftData
import SwiftUI
import UIKit

/// Meldet der Uhr-Verbindung, was nur die Oberfläche weiß: den Pro-Stand und
/// Änderungen, nach denen ein neuer Stand rausgehen soll (Speichern, Wechsel
/// des Bereichs, die App wird aktiv). Die Verbindung selbst beginnt mit dem
/// Start der App, siehe `WatchSyncModel`.
struct WatchSyncModifier: ViewModifier {
    let model: WatchSyncModel
    @Environment(ProAccessManager.self) private var proAccess
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(WatchSyncModel.areaKey) private var selectedAreaID = ""

    func body(content: Content) -> some View {
        content
            .task { refresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refresh() }
            }
            .onChange(of: selectedAreaID) { refresh() }
            .onChange(of: proAccess.knownHasPro) { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
                refresh()
            }
    }

    private func refresh() {
        model.scheduleRefresh(hasPro: proAccess.knownHasPro)
    }
}

/// Beantwortet die Uhr und hält sie auf dem Stand des Telefons. Entsteht beim
/// Start der App: weckt die Uhr das Telefon im Hintergrund, gibt es keine
/// Oberfläche.
///
/// Solange Pro nicht feststeht, geht kein Stand raus. Ohne Oberfläche zählt
/// nur ein Ja der Prüfung, den Pro-Hinweis bekommt die Uhr erst, wenn die
/// Oberfläche das Nein bestätigt hat.
@MainActor
final class WatchSyncModel {
    /// Der in der Hauptansicht gewählte Bereich.
    static let areaKey = "elyraBudget.selectedBudgetGroupID"
    /// Die von der Uhr gebuchten Ausgaben.
    static let bookedKey = "elyraBudget.watchBookedExpenses"

    private let transport: WatchSessionTransport
    private lazy var service = WatchSyncService(transport: transport)
    /// `nil`, wenn der Speicher nicht geöffnet werden konnte: dann bleibt
    /// alles unbeantwortet und die Uhr behält ihre Ausgaben.
    private let context: ModelContext?
    private let defaults: UserDefaults
    private let checkPro: @MainActor () async -> Bool
    private let replanNotifications: @MainActor (ModelContext) async -> Void
    private let bookDue: @MainActor (ModelContext) -> Void
    private let syncAccount: @MainActor (ModelContext) async -> Bool
    private var interfaceHasPro: Bool?
    private var pending: Task<Void, Never>?
    private var waitingExpenses: [(WatchExpenseRequest, (WatchExpenseReply) -> Void)] = []
    /// Die laufende Antwort an die Uhr.
    private(set) var answering: Task<Void, Never>?
    /// The running sync after a booking from the watch.
    private(set) var syncing: Task<Void, Never>?

    init(
        context: ModelContext?,
        transport: WatchSessionTransport? = nil,
        defaults: UserDefaults = .standard,
        checkPro: @escaping @MainActor () async -> Bool = {
            // Eine eigene Instanz: der Stand der Oberfläche bleibt unberührt.
            let access = ProAccessManager()
            await access.refreshEntitlement()
            return access.hasPro
        },
        replanNotifications: @escaping @MainActor (ModelContext) async -> Void = {
            // Prognosen kommen mit der Oberfläche, sie kennt den Pro-Stand.
            await AppNotificationScheduler.replan(from: $0, includesForecasts: false)
        },
        bookDue: @escaping @MainActor (ModelContext) -> Void = WatchSyncModel.bookDueOccurrences,
        syncAccount: @escaping @MainActor (ModelContext) async -> Bool = {
            await SyncCoordinator.shared.syncAutomatically($0)
        }
    ) {
        self.context = context
        self.transport = transport ?? WCSessionTransport()
        self.defaults = defaults
        self.checkPro = checkPro
        self.replanNotifications = replanNotifications
        self.bookDue = bookDue
        self.syncAccount = syncAccount
    }

    /// The automatic bookings that are due. Without an interface nobody else
    /// books them, and the watch would show too much as still free.
    static func bookDueOccurrences(in context: ModelContext) {
        do {
            let goals = try context.fetch(FetchDescriptor<SavingsGoal>())
            try SavingsGoalScheduler.processAutomaticBookings(
                goals: goals,
                transactions: try context.fetch(FetchDescriptor<Transaction>()),
                modelContext: context
            )
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: try context.fetch(FetchDescriptor<FixedCost>()),
                savingsGoals: goals,
                transactions: try context.fetch(FetchDescriptor<Transaction>()),
                modelContext: context
            )
        } catch {
            AppLogger.persistence.error("Fällige Buchungen für die Uhr nicht angelegt: \(error.localizedDescription)")
        }
    }

    func start() {
        transport.onNeedsSnapshot = { [weak self] in self?.answerWatch() }
        transport.onExpense = { [weak self] request, answer in
            guard let self else { return }
            waitingExpenses.append((request, answer))
            // Ohne Oberfläche meldet niemand das Speichern: der neue Stand
            // geht von hier aus raus.
            if bookWaitingExpenses() { answerWatch(replanning: true) }
        }
        transport.start()
        // Neuer Tag oder Monat: die Uhr bekommt den Stand auch dann, wenn
        // sich an den Daten nichts geändert hat.
        dayChange = NotificationCenter.default.addObserver(
            forName: UIApplication.significantTimeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.answerWatch() }
        }
    }

    private var dayChange: (any NSObjectProtocol)?

    /// Änderung in der Oberfläche; schnelle Folgen werden zu einer Sendung.
    func scheduleRefresh(hasPro: Bool?) {
        interfaceHasPro = hasPro
        bookWaitingExpenses()
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self, let hasPro else { return }
            rebuild(hasPro: hasPro, force: false)
        }
    }

    /// Die Uhr wartet: den Stand auf jeden Fall senden. iOS hält die App so
    /// lange wach, bis er raus ist.
    /// Mit `replanning` werden auch die Mitteilungen neu geplant.
    private func answerWatch(replanning: Bool = false) {
        var background = UIBackgroundTaskIdentifier.invalid
        let end: @MainActor () -> Void = {
            guard background != .invalid else { return }
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        background = UIApplication.shared.beginBackgroundTask { end() }
        answering = Task { [weak self] in
            await self?.sendCurrent()
            if replanning, let self, let context = readyContext {
                await replanNotifications(context)
            }
            end()
        }
    }

    private func sendCurrent() async {
        if let context = readyContext { bookDue(context) }
        bookWaitingExpenses()
        let checked = interfaceHasPro == nil ? await checkPro() : false
        // Die Oberfläche kann sich während der Prüfung gemeldet haben.
        guard let hasPro = interfaceHasPro ?? (checked ? true : nil) else {
            service.resend()
            return
        }
        rebuild(hasPro: hasPro, force: true)
    }

    /// Vor dem Holen der eigenen Daten nach einem Gerätewechsel ist der
    /// Speicher leer: eine Ausgabe würde abgelehnt und ginge verloren.
    private var readyContext: ModelContext? {
        defaults.bool(forKey: SwitchMemory.restorePendingKey) ? nil : context
    }

    /// Bucht, was die Uhr geschickt hat. `false`, wenn nichts gebucht wurde.
    @discardableResult
    private func bookWaitingExpenses() -> Bool {
        guard let context = readyContext, !waitingExpenses.isEmpty else { return false }
        let requests = waitingExpenses
        waitingExpenses = []
        var reachedStore = false
        for (request, answer) in requests {
            let reply = WatchExpenseIntake.book(
                request, in: context, alreadyBooked: Set(bookedIDs), renamed: RenamedIDs(defaults: defaults)
            )
            if reply.outcome == .booked || reply.outcome == .duplicate {
                remember(reply.id)
                reachedStore = true
            }
            answer(reply)
            if let userInfo = try? WatchMessage.userInfo(for: reply) {
                transport.send(reply: userInfo)
            }
        }
        if reachedStore { syncAfterBooking(context) }
        return true
    }

    /// Without an interface nothing else syncs: the booking would reach the
    /// account only when the app is opened. After a sync the watch gets what
    /// came from the account, and the notifications are planned with it.
    private func syncAfterBooking(_ context: ModelContext) {
        syncing = Task { [weak self, syncAccount] in
            guard await syncAccount(context) else { return }
            self?.answerWatch(replanning: true)
        }
    }

    /// So viele bleiben gemerkt, damit „Erneut senden“ auch spät nichts
    /// zweimal bucht. Der Stand für die Uhr nennt nur die letzten.
    private static let rememberedIDs = 500
    private static let namedIDs = 30

    private var bookedIDs: [UUID] {
        (defaults.stringArray(forKey: Self.bookedKey) ?? []).compactMap(UUID.init)
    }

    private func remember(_ id: UUID) {
        let ids = bookedIDs.filter { $0 != id } + [id]
        defaults.set(ids.suffix(Self.rememberedIDs).map(\.uuidString), forKey: Self.bookedKey)
    }

    /// How many states were calculated; the tests look at it.
    private(set) var snapshotsBuilt = 0

    private func rebuild(hasPro: Bool, force: Bool) {
        // Without a watch to send to the state is not computed at all. It is
        // when the session becomes usable: `onNeedsSnapshot` forces a rebuild.
        guard transport.canSend else { return }
        snapshotsBuilt += 1
        guard let context = readyContext, var snapshot = try? WatchSyncService.makeSnapshot(
            context: context, hasPro: hasPro,
            persistedAreaID: defaults.string(forKey: Self.areaKey) ?? "",
            renamed: RenamedIDs(defaults: defaults)
        ) else { return }
        if snapshot.hasPro, !bookedIDs.isEmpty { snapshot.bookedExpenseIDs = bookedIDs.suffix(Self.namedIDs) }
        service.push(snapshot, force: force)
    }
}

extension View {
    func syncsWithWatch(_ model: WatchSyncModel) -> some View {
        modifier(WatchSyncModifier(model: model))
    }
}
