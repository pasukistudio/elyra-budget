import SwiftData
import SwiftUI

/// Hält die Uhr auf dem Stand des Telefons: bei jedem Speichern, beim
/// Wechsel des Bereichs, bei Pro-Änderung und wenn die App aktiv wird.
/// Solange Pro noch nicht geprüft ist, geht kein Stand raus, sonst sähe die
/// Uhr beim Start kurz den Pro-Hinweis.
struct WatchSyncModifier: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProAccessManager.self) private var proAccess
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("elyraBudget.selectedBudgetGroupID") private var selectedAreaID = ""

    @State private var model = WatchSyncModel()

    func body(content: Content) -> some View {
        content
            .task {
                model.start()
                refresh()
            }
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
        model.scheduleRefresh(
            context: modelContext,
            hasPro: proAccess.knownHasPro,
            areaID: selectedAreaID
        )
    }
}

/// Bündelt schnelle Änderungen (eine halbe Sekunde) zu einer Sendung.
@MainActor
final class WatchSyncModel {
    private let transport = WCSessionTransport()
    private lazy var service = WatchSyncService(transport: transport)
    private var pending: Task<Void, Never>?
    private var lastInput: (ModelContext, Bool?, String)?
    private var waitingExpenses: [(WatchExpenseRequest, (WatchExpenseReply) -> Void)] = []

    func start() {
        transport.onNeedsSnapshot = { [weak self] in
            guard let self else { return }
            if let (context, hasPro, areaID) = lastInput {
                rebuild(context: context, hasPro: hasPro, areaID: areaID, force: true)
            } else {
                service.resend()
            }
        }
        transport.onExpense = { [weak self] request, answer in
            guard let self else { return }
            waitingExpenses.append((request, answer))
            bookWaitingExpenses()
        }
        transport.start()
    }

    /// Bucht, was die Uhr geschickt hat, sobald der Speicher bekannt ist.
    private func bookWaitingExpenses() {
        guard let (context, _, _) = lastInput else { return }
        let requests = waitingExpenses
        waitingExpenses = []
        for (request, answer) in requests {
            let reply = WatchExpenseIntake.book(request, in: context)
            answer(reply)
            if let userInfo = try? WatchMessage.userInfo(for: reply) {
                transport.send(reply: userInfo)
            }
        }
    }

    func scheduleRefresh(context: ModelContext, hasPro: Bool?, areaID: String) {
        lastInput = (context, hasPro, areaID)
        bookWaitingExpenses()
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.rebuild(context: context, hasPro: hasPro, areaID: areaID, force: false)
        }
    }

    private func rebuild(context: ModelContext, hasPro: Bool?, areaID: String, force: Bool) {
        guard let hasPro, let snapshot = try? WatchSyncService.makeSnapshot(
            context: context, hasPro: hasPro, persistedAreaID: areaID
        ) else { return }
        service.push(snapshot)
        if force { service.resend() }
    }
}

extension View {
    func syncsWithWatch() -> some View {
        modifier(WatchSyncModifier())
    }
}
