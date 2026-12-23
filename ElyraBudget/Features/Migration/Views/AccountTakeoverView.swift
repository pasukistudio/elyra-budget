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
    @State private var savedBackup: BackupFile?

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
                Text("Du hast dich mit einem anderen Konto angemeldet. „Daten übernehmen“ kopiert die Daten dieses Geräts in das Konto; im bisherigen Konto bleibt alles, wie es ist. „Gerät zurücksetzen“ sichert die Daten dieses Geräts in einer Datei, entfernt sie vom Gerät und holt stattdessen, was im Konto liegt, oder startet leer, wenn dort nichts liegt. Die Sicherung kannst du danach teilen oder in Dateien ablegen.")
            }
            .sheet(item: $savedBackup) { backup in
                BackupSavedView(backup: backup.url)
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
                let backend = SupabaseSyncBackend()
                let remote = Set(try await backend.householdIDs())
                // Without knowing who else is in them, nothing is taken over.
                let shared = try await backend.sharedHouseholdIDs()
                let foreign = AccountTakeover.otherAccountsHouseholds(besides: user).subtracting(remote)
                // No sync may upload while the IDs change.
                try await SyncCoordinator.shared.exclusively {
                    try AccountTakeover.keepData(modelContext, user: user, foreign: foreign, knownAreas: remote, shared: shared) {
                        try AccountTakeover.rememberAccount(user)
                    }
                }
                await SyncCoordinator.shared.sync(modelContext)
            } catch {
                errorTitle = String(localized: "Übernehmen nicht möglich")
                errorMessage = ServerMessage.german(error)
            }
        }
    }

    private func resetDevice() {
        let user = user
        Task {
            do {
                // No sync may write back while the data goes.
                var backup: URL?
                try await SyncCoordinator.shared.exclusively {
                    backup = try AccountTakeover.resetDevice(
                        modelContext,
                        backupDirectory: URL.documentsDirectory.appending(path: "Sicherungen"),
                        user: user
                    )
                }
                // The backup is the only copy of the old data: offer it first.
                savedBackup = backup.map(BackupFile.init)
                await SyncCoordinator.shared.sync(modelContext)
                _ = try BudgetGroupMigration.ensureDefaultGroupAndMigrate(in: modelContext)
            } catch {
                errorTitle = String(localized: "Zurücksetzen nicht möglich")
                errorMessage = ServerMessage.german(error)
            }
        }
    }
}

extension View {
    func accountTakeover() -> some View { modifier(AccountTakeoverModifier()) }
}

private struct BackupFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Shown after the device was reset: the backup of the old data can be kept
/// somewhere of the person's own, in Files or sent elsewhere.
private struct BackupSavedView: View {
    let backup: URL
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 44

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.system(size: iconSize))
                    .foregroundStyle(.tint)
                Text("Sicherung angelegt")
                    .font(.title2.bold())
                Text("Die bisherigen Daten dieses Geräts liegen in einer Sicherungsdatei. Lege sie in Dateien ab oder teile sie, damit du sie später wieder einspielen kannst.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                ShareLink(item: backup) {
                    Label("Sicherung teilen oder in Dateien sichern", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button("Fertig") { dismiss() }
            }
            .padding(24)
        }
        .presentationDetents([.medium])
        #if os(macOS)
        .frame(width: 420, height: 340)
        #endif
    }
}
