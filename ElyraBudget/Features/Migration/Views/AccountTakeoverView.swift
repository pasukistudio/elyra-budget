// Account feature: built where ACCOUNT is set (see the project settings).
#if ACCOUNT
import Supabase
import SwiftData
import SwiftUI

/// Asks what to do with the data on this device after signing in with another
/// account. The sync waits for the answer.
private struct AccountTakeoverModifier: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AccountTakeover.pendingKey) private var pending = ""
    @State private var user: UUID?
    @State private var errorMessage: String?

    private var isAsking: Bool {
        guard let user else { return false }
        return pending == SyncFormat.key(user)
    }

    func body(content: Content) -> some View {
        content
            .task {
                user = BackendClient.shared.auth.currentSession?.user.id
                for await (_, session) in BackendClient.shared.auth.authStateChanges {
                    user = session?.user.id
                }
            }
            .alert(
                "Daten aus diesem Gerät übernehmen?",
                isPresented: Binding(get: { isAsking }, set: { _ in })
            ) {
                Button("Daten übernehmen") {
                    AccountTakeover.keepData()
                    Task { await SyncCoordinator.shared.sync(modelContext) }
                }
                Button("Gerät zurücksetzen", role: .destructive) { resetDevice() }
            } message: {
                Text("Du hast dich mit einem anderen Konto angemeldet. „Daten übernehmen“ kopiert die Daten dieses Geräts in das Konto. „Gerät zurücksetzen“ entfernt sie vom Gerät und holt stattdessen, was im Konto liegt, oder startet leer, wenn dort nichts liegt.")
            }
            .alert(
                "Zurücksetzen nicht möglich",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func resetDevice() {
        Task {
            do {
                // No sync may write back while the data goes.
                try await SyncCoordinator.shared.exclusively {
                    try AccountTakeover.resetDevice(modelContext)
                }
                await SyncCoordinator.shared.sync(modelContext)
                _ = try BudgetGroupMigration.ensureDefaultGroupAndMigrate(in: modelContext)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

extension View {
    func accountTakeover() -> some View { modifier(AccountTakeoverModifier()) }
}
#endif
