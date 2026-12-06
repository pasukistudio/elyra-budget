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
    @State private var errorTitle = ""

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
                Button("Daten übernehmen") { keepData() }
                Button("Gerät zurücksetzen", role: .destructive) { resetDevice() }
            } message: {
                Text("Du hast dich mit einem anderen Konto angemeldet. „Daten übernehmen“ kopiert die Daten dieses Geräts in das Konto; im bisherigen Konto bleibt alles, wie es ist. „Gerät zurücksetzen“ sichert die Daten dieses Geräts in einer Datei, entfernt sie vom Gerät und holt stattdessen, was im Konto liegt, oder startet leer, wenn dort nichts liegt.")
            }
            .onReceive(NotificationCenter.default.publisher(for: OldICloudInvitation.declined)) { _ in
                errorTitle = "Einladung aus iCloud"
                errorMessage = OldICloudInvitation.hint
            }
            .alert(
                errorTitle,
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func keepData() {
        guard let user else { return }
        Task {
            do {
                // Areas the new account already has keep their IDs.
                let remote = Set(try await SupabaseSyncBackend().householdIDs())
                let foreign = AccountTakeover.otherAccountsHouseholds(besides: user).subtracting(remote)
                // No sync may upload while the IDs change.
                try await SyncCoordinator.shared.exclusively {
                    try AccountTakeover.keepData(modelContext, user: user, foreign: foreign, knownAreas: remote) {
                        try AccountTakeover.rememberAccount(user)
                    }
                }
                await SyncCoordinator.shared.sync(modelContext)
            } catch {
                errorTitle = "Übernehmen nicht möglich"
                errorMessage = ServerMessage.german(error)
            }
        }
    }

    private func resetDevice() {
        let user = user
        Task {
            do {
                // No sync may write back while the data goes.
                try await SyncCoordinator.shared.exclusively {
                    try AccountTakeover.resetDevice(
                        modelContext,
                        backupDirectory: URL.documentsDirectory.appending(path: "Sicherungen"),
                        user: user
                    )
                }
                await SyncCoordinator.shared.sync(modelContext)
                _ = try BudgetGroupMigration.ensureDefaultGroupAndMigrate(in: modelContext)
            } catch {
                errorTitle = "Zurücksetzen nicht möglich"
                errorMessage = ServerMessage.german(error)
            }
        }
    }
}

extension View {
    func accountTakeover() -> some View { modifier(AccountTakeoverModifier()) }
}
#endif
