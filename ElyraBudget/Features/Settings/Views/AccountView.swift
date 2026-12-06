// Account feature: built where ACCOUNT is set (see the project settings).
#if ACCOUNT
import AuthenticationServices
import SwiftData
import SwiftUI

/// What the account page offers, depending on sign-in and switch.
enum AccountPageState: Equatable {
    case signedOut
    /// Signed out after the switch: nothing syncs until the next sign-in.
    case signedOutAfterSwitch
    /// Signed in, but the data has not moved to the account yet.
    case notSwitched
    case syncing

    init(isSignedIn: Bool, isSwitched: Bool) {
        switch (isSignedIn, isSwitched) {
        case (false, false): self = .signedOut
        case (false, true): self = .signedOutAfterSwitch
        case (true, false): self = .notSwitched
        case (true, true): self = .syncing
        }
    }

    /// A new user who is signed out has not switched from anything.
    static func switched(isSignedIn: Bool) -> Bool {
        AppRuntimeConfiguration.isAccountSwitched
            && !(SwitchStage.isAccountOnly() && !SwitchStage.isCompleted && !isSignedIn)
    }

    /// Short line below "Konto" in the settings.
    func summary(email: String?) -> String {
        switch self {
        case .signedOut: "Nicht angemeldet"
        case .signedOutAfterSwitch: "Abgemeldet – kein Abgleich"
        case .notSwitched: "Umstellung offen"
        case .syncing: email ?? "Mit Apple angemeldet"
        }
    }
}

/// The way into the account, near the top of the settings.
struct AccountSettingsSection: View {
    @State private var account = AccountService()

    private var state: AccountPageState {
        AccountPageState(isSignedIn: account.isSignedIn, isSwitched: AccountPageState.switched(isSignedIn: account.isSignedIn))
    }

    var body: some View {
        Section {
            NavigationLink {
                AccountView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Konto")
                        Text(state.summary(email: account.email))
                            .font(.footnote)
                            .foregroundStyle(state == .signedOutAfterSwitch ? .orange : .secondary)
                    }
                } icon: {
                    Image(systemName: "person.crop.circle")
                }
            }
        }
        .task { await account.observeSession() }
    }
}

struct AccountView: View {
    @State private var account = AccountService()
    @Environment(\.modelContext) private var modelContext
    @Environment(\.authorizationController) private var authorizationController
    @AppStorage(SyncCoordinator.automaticKey) private var automaticSync = false
    @State private var coordinator = SyncCoordinator.shared
    @State private var confirmingSignOut = false
    @State private var confirmingDeletion = false
    @State private var showingAssistant = false
    @State private var showingJoin = false

    private var state: AccountPageState {
        AccountPageState(isSignedIn: account.isSignedIn, isSwitched: AccountPageState.switched(isSignedIn: account.isSignedIn))
    }

    private var offersAssistant: Bool {
        SwitchStage.current().offersAssistant && !SwitchStage.isCompleted && !SwitchStage.isAccountOnly()
    }

    static let signedOutHint = "Du bist abgemeldet. Deine Daten bleiben auf diesem Gerät, es wird aber nichts abgeglichen."
    static let signOutAlertText = "Deine Daten bleiben auf diesem Gerät. Bis du dich wieder anmeldest, wird nichts abgeglichen."

    var body: some View {
        Form {
            switch state {
            case .signedOut:
                introSection("Mit einem Konto werden deine Daten abgeglichen, und du kannst Budgetbereiche mit anderen teilen.")
                if offersAssistant {
                    assistantSection
                } else {
                    SignInSections(account: account)
                }
            case .signedOutAfterSwitch:
                introSection(Self.signedOutHint)
                SignInSections(account: account)
            case .notSwitched:
                identitySection
                assistantSection
                signOutSection
                deletionSection
            case .syncing:
                identitySection
                syncSection
                heldDeletionSections
                lostAreaSections
                sharingSection
                signOutSection
                deletionSection
            }

            if let message = account.errorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .disabled(account.isWorking)
        .navigationTitle("Konto")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(isPresented: $showingAssistant) {
            MigrationAssistantView()
        }
        .sheet(isPresented: $showingJoin) {
            AccountJoinView()
        }
        .task {
            await account.observeSession()
        }
    }

    private func introSection(_ text: String) -> some View {
        Section {
            Text(text)
        }
    }

    private var assistantSection: some View {
        Section {
            Button("Auf das Konto umstellen") {
                showingAssistant = true
            }
            // Without a running switch there is nothing to start yet.
            .disabled(!offersAssistant)
        } footer: {
            Text(offersAssistant
                 ? "Der Assistent sichert deine Daten und überträgt sie in dein Konto."
                 : "Die Umstellung hat noch nicht begonnen. Die App sagt dir Bescheid.")
        }
    }

    private var identitySection: some View {
        Section {
            LabeledContent("Angemeldet als", value: account.email ?? "Apple-Konto")
        }
    }

    private var syncSection: some View {
        Section {
            if coordinator.waitsForRestart {
                Label(AccountSwitchRestartHint.text, systemImage: "arrow.clockwise.circle.fill")
            } else {
                LabeledContent("Zuletzt abgeglichen") {
                    if coordinator.isRunning {
                        ProgressView()
                    } else if let date = coordinator.lastSuccess {
                        Text(date, format: .relative(presentation: .named))
                    } else {
                        Text("Noch nie")
                    }
                }
                Button("Jetzt abgleichen") {
                    Task { await coordinator.sync(modelContext) }
                }
                .disabled(coordinator.isRunning)
                Toggle("Automatisch abgleichen", isOn: $automaticSync)
            }
            ForEach(coordinator.problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Abgleich")
        } footer: {
            if !automaticSync, !coordinator.waitsForRestart {
                Text("Änderungen werden nur übertragen, wenn du auf „Jetzt abgleichen“ tippst.")
            }
        }
    }

    private var heldDeletionSections: some View {
        ForEach(coordinator.heldDeletions) { held in
            HeldDeletionSection(held: held) { account.errorMessage = $0 }
        }
    }

    private var lostAreaSections: some View {
        ForEach(coordinator.lostAreas) { area in
            LostAreaSection(area: area) { account.errorMessage = $0 }
        }
    }

    private var sharingSection: some View {
        Section {
            Button("Bereich beitreten") {
                showingJoin = true
            }
        } header: {
            Text("Gemeinsam nutzen")
        } footer: {
            Text("Zum Einladen öffne den Budgetbereich und tippe auf „Teilen & Mitglieder“.")
        }
    }

    private var signOutSection: some View {
        Section {
            Button("Abmelden") {
                confirmingSignOut = true
            }
            .alert("Abmelden?", isPresented: $confirmingSignOut) {
                Button("Abmelden", role: .destructive) {
                    Task { await account.signOut() }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text(AppRuntimeConfiguration.isAccountSwitched ? Self.signOutAlertText : "Deine Daten bleiben auf diesem Gerät.")
            }
        }
    }

    /// A fresh code from Apple; only that allows ending the sign-in.
    private func appleCode() async throws -> String {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        let result = try await authorizationController.performRequest(request)
        guard case .appleID(let credential) = result,
              let data = credential.authorizationCode,
              let code = String(data: data, encoding: .utf8) else {
            throw ASAuthorizationError(.invalidResponse)
        }
        return code
    }

    private var deletionSection: some View {
        Section {
            Button("Konto löschen", role: .destructive) {
                confirmingDeletion = true
            }
            .alert("Konto wirklich löschen?", isPresented: $confirmingDeletion) {
                Button("Konto löschen", role: .destructive) {
                    Task { await account.deleteAccount(appleCode: appleCode) }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Dein Konto und deine Daten auf dem Server werden gelöscht, auch die Belege. Das lässt sich nicht rückgängig machen. Mit Apple angemeldet? Dann bestätigst du das noch einmal bei Apple.")
            }
        } footer: {
            Text("Geteilte Bereiche gehen an ein anderes Mitglied. Die Daten auf diesem Gerät bleiben.")
        }
    }
}

/// An area whose upload waits because it would delete many entries at once,
/// with the two ways to settle it.
private struct HeldDeletionSection: View {
    let held: SyncHeldDeletions
    let failed: (String) -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var confirmingDeletion = false

    var body: some View {
        Section {
            Label("In „\(held.name)“ fehlen \(held.count) Einträge, die im Konto noch da sind. Der Abgleich dieses Bereichs wartet auf dich.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            Button("Aus dem Konto wiederherstellen") {
                Task {
                    do {
                        try await SyncCoordinator.shared.restoreMissing(in: held.id, context: modelContext)
                    } catch {
                        failed(ServerMessage.german(error))
                    }
                }
            }
            Button("Auch im Konto löschen", role: .destructive) {
                confirmingDeletion = true
            }
            .alert("\(held.count) Einträge löschen?", isPresented: $confirmingDeletion) {
                Button("Löschen", role: .destructive) {
                    Task {
                        do {
                            try await SyncCoordinator.shared.allowDeletions(in: held.id, count: held.count, context: modelContext)
                        } catch {
                            failed(ServerMessage.german(error))
                        }
                    }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Die Einträge werden im Konto und auf allen Geräten gelöscht, die „\(held.name)“ nutzen. Das lässt sich nicht rückgängig machen.")
            }
        } footer: {
            Text("„Wiederherstellen“ holt die fehlenden Einträge zurück auf dieses Gerät. Wähle „Auch im Konto löschen“ nur, wenn du sie selbst gelöscht hast.")
        }
    }
}

/// One area the account no longer has, with the two ways to settle it.
private struct LostAreaSection: View {
    let area: SyncLostArea
    let failed: (String) -> Void

    @Environment(\.modelContext) private var modelContext
    @Query private var groups: [BudgetGroup]
    @State private var confirmingRemoval = false

    private var group: BudgetGroup? {
        groups.first { $0.id == area.id }
    }

    private var isPermanent: Bool {
        group.map { BudgetGroup.isPermanent($0, among: groups) } ?? false
    }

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
            if !isPermanent {
                Button("Vom Gerät löschen", role: .destructive) {
                    confirmingRemoval = true
                }
                .alert("„\(area.name)“ löschen?", isPresented: $confirmingRemoval) {
                    Button("Löschen", role: .destructive) {
                        guard let group else { return }
                        AreaRemoval.leave.perform(on: group, context: modelContext)
                        SyncCoordinator.shared.dropLostArea(area.id)
                    }
                    Button("Abbrechen", role: .cancel) {}
                } message: {
                    Text("Entfernt werden von diesem Gerät: \(group?.contentsSummary ?? "keine Einträge"). Das lässt sich nicht rückgängig machen.")
                }
            }
        } footer: {
            Text("Du wurdest entfernt, oder der Bereich wurde im Konto gelöscht. Behaltene Bereiche werden nicht mehr abgeglichen.")
        }
    }
}

#if DEBUG
/// Tools for testing the sync; not part of the account page.
struct AccountToolsView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SyncCoordinator.automaticKey) private var automaticSync = false
    @State private var coordinator = SyncCoordinator.shared
    @State private var check: TransferCheck.Result?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Button(coordinator.isRunning ? "Gleicht ab …" : "Jetzt abgleichen") {
                    Task { await coordinator.sync(modelContext) }
                }
                .disabled(coordinator.isRunning)
                Toggle("Automatisch abgleichen", isOn: $automaticSync)
                if let summary = coordinator.lastSummary {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Abgleich")
            } footer: {
                Text("Auch ohne Umstellung: lädt alle Bereiche in das Supabase-Projekt. Nur mit Testdaten verwenden.")
            }

            Section {
                Button("Daten prüfen") {
                    do {
                        check = try TransferCheck.run(modelContext)
                    } catch {
                        errorMessage = ServerMessage.german(error)
                    }
                }
                if let check {
                    ForEach(check.areas, id: \.name) { area in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(area.name).font(.headline)
                            Text("\(ContentsCount.noun(area.transactions, "Buchung", "Buchungen")) (Summe \(area.transactionSum.formatted())), \(ContentsCount.noun(area.budgets, "Budget", "Budgets")), \(area.fixedCosts) Fixkosten, \(ContentsCount.noun(area.savingsGoals, "Sparziel", "Sparziele")), \(ContentsCount.noun(area.contributions, "Beitrag", "Beiträge")) (Summe \(area.contributionSum.formatted()))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if check.problems.isEmpty {
                        Label("Keine Probleme gefunden", systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                    } else {
                        ForEach(check.problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            } header: {
                Text("Vorabprüfung")
            } footer: {
                Text("Liest nur. Die Zahlen dienen zum Vergleich vor und nach der Übertragung.")
            }
        }
        .navigationTitle("Konto-Werkzeuge")
    }
}
#endif
#endif
