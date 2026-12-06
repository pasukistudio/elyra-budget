import SwiftData
import SwiftUI

/// Hält die Uhr auf dem Stand des Telefons: bei jedem Speichern, beim
/// Wechsel des Bereichs, bei Pro-Änderung und wenn die App aktiv wird.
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
            .onChange(of: proAccess.hasPro) { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
                refresh()
            }
    }

    private func refresh() {
        model.scheduleRefresh(
            context: modelContext,
            hasPro: proAccess.hasPro,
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
    private var lastInput: (ModelContext, Bool, String)?

    func start() {
        transport.onNeedsSnapshot = { [weak self] in
            guard let self else { return }
            if let (context, hasPro, areaID) = lastInput {
                rebuild(context: context, hasPro: hasPro, areaID: areaID, force: true)
            } else {
                service.resend()
            }
        }
        transport.start()
    }

    func scheduleRefresh(context: ModelContext, hasPro: Bool, areaID: String) {
        lastInput = (context, hasPro, areaID)
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.rebuild(context: context, hasPro: hasPro, areaID: areaID, force: false)
        }
    }

    private func rebuild(context: ModelContext, hasPro: Bool, areaID: String, force: Bool) {
        guard let snapshot = try? WatchSyncService.makeSnapshot(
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
