import SwiftData
import SwiftUI

/// Konto und Abgleich im Einstellungsfenster, auf derselben Logik wie iOS.
struct MacAccountSettings: View {
    /// „Mit Apple anmelden“ braucht eine Berechtigung mit Provisioning-Profil,
    /// die es für die Mac-App noch nicht gibt.
    static let appleSignInAvailable = false

    @Environment(\.modelContext) private var context
    @AppStorage(SyncCoordinator.automaticKey) private var automaticSync = false
    @State private var account = AccountService()
    @State private var coordinator = SyncCoordinator.shared
    @State private var confirmingSignOut = false
    /// Eine neue Zahl leert das Anmeldeformular.
    @State private var formGeneration = 0

    private var hasSignedInBefore: Bool {
        !(AccountState.isAccountOnly() && !AccountState.isCompleted)
    }

    var body: some View {
        Form {
            if account.isSignedIn {
                signedIn
            } else {
                Section {
                    Text(hasSignedInBefore
                         ? String(localized: "Du bist abgemeldet. Deine Daten bleiben auf diesem Gerät, es wird aber nichts abgeglichen.")
                         : String(localized: "Deine Daten liegen nur auf diesem Gerät. Mit einem Konto sind sie gesichert, auf deinen Geräten abgeglichen, und du kannst Bereiche mit anderen teilen."))
                } footer: {
                    if !Self.appleSignInAvailable {
                        Text("Mit Apple angemeldet? Die Anmeldung mit Apple kommt auf dem Mac später.")
                    }
                }
                SignInSections(account: account, showsApple: Self.appleSignInAvailable)
                    .id(formGeneration)
            }
            if let message = account.errorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(account.isWorking)
        .onChange(of: account.isSignedIn) { _, _ in formGeneration += 1 }
        .task { await account.observeSession() }
        .onDisappear { coordinator.supersededSeen() }
    }

    @ViewBuilder
    private var signedIn: some View {
        Section {
            LabeledContent("Angemeldet als", value: account.email ?? String(localized: "Apple-Konto"))
        }
        Section {
            LabeledContent("Zuletzt abgeglichen") {
                if coordinator.isRunning {
                    ProgressView().controlSize(.small)
                } else if let date = coordinator.lastSuccess {
                    Text(date, format: .relative(presentation: .named))
                } else {
                    Text("Noch nie")
                }
            }
            Button("Jetzt abgleichen") {
                Task { await coordinator.sync(context) }
            }
            .disabled(coordinator.isRunning)
            Toggle("Automatisch abgleichen", isOn: $automaticSync)
            let notes = coordinator.problems + SyncCoordinator.supersededNote(coordinator.superseded)
            ForEach(notes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Abgleich")
        }
        ForEach(coordinator.heldDeletions) { held in
            MacHeldDeletionSection(held: held) { account.errorMessage = $0 }
        }
        ForEach(coordinator.lostAreas) { area in
            MacLostAreaSection(area: area) { account.errorMessage = $0 }
        }
        Section {
            Button("Abmelden …") { confirmingSignOut = true }
                .confirmationDialog("Abmelden?", isPresented: $confirmingSignOut) {
                    Button("Abmelden", role: .destructive) {
                        Task { await account.signOut() }
                    }
                } message: {
                    Text("Deine Daten bleiben auf diesem Gerät. Bis du dich wieder anmeldest, wird nichts abgeglichen.")
                }
        } footer: {
            Text("Teilen, Einladen und Konto löschen gehen vorerst auf dem iPhone.")
        }
    }
}

/// Ein Bereich, dessen Hochladen viel löschen würde.
private struct MacHeldDeletionSection: View {
    let held: SyncHeldDeletions
    let failed: (String) -> Void

    @Environment(\.modelContext) private var context
    @State private var confirming = false

    var body: some View {
        Section {
            Label("In „\(held.name)“ fehlen \(held.count) Einträge, die im Konto noch da sind. Der Abgleich dieses Bereichs wartet auf dich.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            Button("Aus dem Konto wiederherstellen") {
                run { try await SyncCoordinator.shared.restoreMissing(in: held.id, context: context) }
            }
            Button("Auch im Konto löschen …", role: .destructive) { confirming = true }
                .confirmationDialog("\(held.count) Einträge löschen?", isPresented: $confirming) {
                    Button("Löschen", role: .destructive) {
                        run {
                            try await SyncCoordinator.shared.allowDeletions(
                                in: held.id, count: held.count, context: context
                            )
                        }
                    }
                } message: {
                    Text("Die Einträge werden im Konto und auf allen Geräten gelöscht, die „\(held.name)“ nutzen. Das lässt sich nicht rückgängig machen.")
                }
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { failed(ServerMessage.german(error)) }
        }
    }
}

/// Ein Bereich, den das Konto nicht mehr hat.
private struct MacLostAreaSection: View {
    let area: SyncLostArea
    let failed: (String) -> Void

    var body: some View {
        Section {
            Label("„\(area.name)“ ist nicht mehr in deinem Konto.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            Button("Auf diesem Gerät behalten") {
                Task {
                    do {
                        try await SyncCoordinator.shared.keepOnThisDevice(area.id)
                    } catch {
                        failed(ServerMessage.german(error))
                    }
                }
            }
        }
    }
}
