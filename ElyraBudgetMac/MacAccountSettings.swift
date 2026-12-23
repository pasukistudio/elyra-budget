import SwiftData
import SwiftUI

/// Konto und Abgleich im Einstellungsfenster, auf derselben Logik wie iOS.
struct MacAccountSettings: View {
    @Environment(\.modelContext) private var context
    @AppStorage(SyncCoordinator.automaticKey) private var automaticSync = false
    @State private var account = AccountService()
    @State private var coordinator = SyncCoordinator.shared
    @State private var confirmingSignOut = false
    /// Eine neue Zahl leert das Anmeldeformular.
    @State private var formGeneration = 0

    /// Nur im Demo-Start: zeigt die angemeldete Ansicht ohne Konto, um sie
    /// prüfen zu können. Server und gespeicherte Anmeldung bleiben aus.
    private var isPreview: Bool {
        #if DEBUG
        AppRuntimeConfiguration.isOfflineDemo()
            && ProcessInfo.processInfo.environment["ELYRA_MAC_ACCOUNT_PREVIEW"] != nil
        #else
        false
        #endif
    }

    private var isSignedIn: Bool { account.isSignedIn || isPreview }

    private var needsScrolling: Bool {
        isSignedIn && !(coordinator.heldDeletions.isEmpty && coordinator.lostAreas.isEmpty
            && coordinator.problems.isEmpty && coordinator.superseded == 0)
    }

    var body: some View {
        Form {
            if isSignedIn {
                signedIn
            } else {
                header(
                    symbol: "person.crop.circle",
                    title: String(localized: "Elyra-Konto"),
                    text: AccountState.hasUsedAccount()
                        ? String(localized: "Du bist abgemeldet. Deine Daten bleiben auf diesem Gerät, es wird aber nichts abgeglichen.")
                        : String(localized: "Deine Daten liegen nur auf diesem Gerät. Mit einem Konto sind sie gesichert, auf deinen Geräten abgeglichen, und du kannst Bereiche mit anderen teilen.")
                )
                MacSignInSection(account: account)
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
        // So hoch wie der Inhalt; nur mit offenen Punkten rollt der Reiter.
        .scrollDisabled(!needsScrolling)
        .fixedSize(horizontal: false, vertical: !needsScrolling)
        .frame(height: needsScrolling ? 520 : nil)
        .disabled(account.isWorking)
        .onChange(of: account.isSignedIn) { _, _ in formGeneration += 1 }
        .task { await account.observeSession() }
        .onDisappear { coordinator.supersededSeen() }
    }

    private func header(symbol: String, title: String, text: String) -> some View {
        Section {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.tint)
                    .padding(.bottom, 2)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var signedIn: some View {
        header(
            symbol: "person.crop.circle.badge.checkmark",
            title: account.email ?? String(localized: "Apple-Konto"),
            text: String(localized: "Angemeldet. Deine Daten werden mit deinem Konto abgeglichen.")
        )
        Section {
            Toggle("Automatisch abgleichen", isOn: $automaticSync)
            LabeledContent("Zuletzt abgeglichen") {
                HStack(spacing: 10) {
                    if coordinator.isRunning {
                        ProgressView().controlSize(.small)
                    } else if let date = coordinator.lastSuccess {
                        Text(date, format: .relative(presentation: .named))
                    } else {
                        Text("Noch nie")
                    }
                    Button("Jetzt abgleichen") {
                        Task { await coordinator.sync(context) }
                    }
                    .disabled(coordinator.isRunning)
                }
            }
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
            LabeledContent("Auf diesem Mac") {
                Button("Abmelden …") { confirmingSignOut = true }
                    .confirmationDialog("Abmelden?", isPresented: $confirmingSignOut) {
                        Button("Abmelden", role: .destructive) {
                            Task { await account.signOut() }
                        }
                    } message: {
                        Text("Deine Daten bleiben auf diesem Gerät. Bis du dich wieder anmeldest, wird nichts abgeglichen.")
                    }
            }
        } footer: {
            footnote("Teilen, Einladen und Konto löschen gehen vorerst auf dem iPhone.")
        }
    }
}

/// Anmeldung mit E-Mail-Code. „Mit Apple anmelden“ fehlt, bis es für die
/// Mac-App ein Provisioning-Profil gibt.
private struct MacSignInSection: View {
    let account: AccountService

    @State private var email = ""
    @State private var code = ""
    /// Die Adresse, an die der Code ging.
    @State private var sentTo: String?

    private var cleanedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var canSend: Bool { cleanedEmail.contains("@") }
    private var canVerify: Bool { sentTo != nil && !code.isEmpty }

    var body: some View {
        Section {
            TextField("E-Mail-Adresse", text: $email, prompt: Text(verbatim: String(localized: "name@beispiel.de")))
                .multilineTextAlignment(.leading)
                .textContentType(.emailAddress)
                .autocorrectionDisabled()
                .onSubmit { if canSend { send() } }
            if sentTo != nil {
                TextField("Code", text: $code, prompt: Text("Code aus der E-Mail"))
                    .textContentType(.oneTimeCode)
                    .onSubmit { if canVerify { verify() } }
            }
            HStack {
                Spacer()
                if account.isWorking {
                    ProgressView().controlSize(.small)
                }
                if sentTo == nil {
                    Button("Code senden") { send() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSend)
                } else {
                    Button("Code erneut senden") { send() }
                        .disabled(!canSend)
                    Button("Anmelden") { verify() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canVerify)
                }
            }
        } header: {
            Text("Mit E-Mail anmelden")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let sentTo {
                    footnote("Der Code ging an \(sentTo).")
                }
                footnote("Mit Apple angemeldet? Die Anmeldung mit Apple kommt auf dem Mac später.")
            }
        }
    }

    private func send() {
        let address = cleanedEmail
        Task {
            if await account.sendCode(to: address) { sentTo = address }
        }
    }

    private func verify() {
        guard let sentTo else { return }
        Task { await account.verify(code: code, email: sentTo) }
    }
}

private func footnote(_ text: LocalizedStringKey) -> some View {
    Text(text)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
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
