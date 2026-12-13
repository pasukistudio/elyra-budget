import AuthenticationServices
import SwiftData
import SwiftUI

/// What the account page offers, depending on the sign-in.
enum AccountPageState: Equatable {
    /// Never signed in: the data lives on this device only.
    case signedOut
    /// Signed out again: nothing syncs until the next sign-in.
    case signedOutAgain
    case syncing

    init(isSignedIn: Bool, hasSignedInBefore: Bool) {
        switch (isSignedIn, hasSignedInBefore) {
        case (true, _): self = .syncing
        case (false, false): self = .signedOut
        case (false, true): self = .signedOutAgain
        }
    }

    /// An install that never synced is `accountOnly` and not completed.
    static func hasSignedInBefore(_ defaults: UserDefaults = .standard) -> Bool {
        !(AccountState.isAccountOnly(defaults) && !defaults.bool(forKey: AccountState.completedKey))
    }

    static let localOnlyHint = String(localized: "Deine Daten liegen nur auf diesem Gerät. Mit einem Konto sind sie gesichert.")

    /// Short line below "Konto" in the settings.
    func summary(email: String?) -> String {
        switch self {
        case .signedOut: String(localized: "Nicht angemeldet")
        case .signedOutAgain: String(localized: "Abgemeldet – kein Abgleich")
        case .syncing: email ?? String(localized: "Mit Apple angemeldet")
        }
    }
}

/// The way into the account, a row of the card at the top of the settings.
struct AccountSettingsSection<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @State private var account = AccountService()
    @Environment(\.modelContext) private var modelContext

    private var state: AccountPageState {
        AccountPageState(isSignedIn: account.isSignedIn, hasSignedInBefore: AccountPageState.hasSignedInBefore())
    }

    var body: some View {
        Section {
            leading
            NavigationLink {
                AccountView()
            } label: {
                AdaptiveStack {
                    SettingsRowLabel(title: "Konto", symbol: "person.badge.key.fill")
                    Spacer(minLength: 0)
                    Text(state.summary(email: account.email))
                        .font(.subheadline)
                        .foregroundStyle(state == .signedOutAgain ? .orange : .secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            .task { await account.observeSession() }
            trailing
        } footer: {
            // Quiet note, no pressure: only for whoever has data and no account.
            if !account.isSignedIn, (try? AccountTakeover.hasLocalData(modelContext)) != false {
                Text(AccountPageState.localOnlyHint)
            }
        }
    }
}

struct AccountView: View {
    @State private var account = AccountService()
    @Environment(\.modelContext) private var modelContext
    @Environment(\.authorizationController) private var authorizationController
    @AppStorage(SyncCoordinator.automaticKey) private var automaticSync = false
    @State private var coordinator = SyncCoordinator.shared
    @State private var sharing = SharingStatusStore.shared
    @Query private var areas: [BudgetGroup]
    @State private var confirmingSignOut = false
    @State private var confirmingDeletion = false
    @State private var showingJoin = false
    /// A new number starts the sign-in form empty again.
    @State private var signInFormGeneration = 0

    private var state: AccountPageState {
        AccountPageState(isSignedIn: account.isSignedIn, hasSignedInBefore: AccountPageState.hasSignedInBefore())
    }

    static let signedOutIntro = String(localized: "Deine Daten liegen nur auf diesem Gerät. Mit einem Konto sind sie gesichert, auf deinen Geräten abgeglichen, und du kannst Budgetbereiche mit anderen teilen.")
    static let signedOutHint = String(localized: "Du bist abgemeldet. Deine Daten bleiben auf diesem Gerät, es wird aber nichts abgeglichen.")
    static let signOutAlertText = String(localized: "Deine Daten bleiben auf diesem Gerät. Bis du dich wieder anmeldest, wird nichts abgeglichen.")

    var body: some View {
        Form {
            switch state {
            case .signedOut:
                introSection(Self.signedOutIntro)
                SignInSections(account: account)
                    .id(signInFormGeneration)
            case .signedOutAgain:
                introSection(Self.signedOutHint)
                SignInSections(account: account)
                    .id(signInFormGeneration)
            case .syncing:
                identitySection
                syncSection
                sharingNoticeSection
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
        // Signing out or deleting the account: no old address or used code.
        .onChange(of: account.isSignedIn) { _, _ in signInFormGeneration += 1 }
        .navigationTitle("Konto")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(isPresented: $showingJoin) {
            AccountJoinView()
        }
        .task {
            await account.observeSession()
        }
        .task { await sharing.refresh(force: true) }
        // The note about replaced changes has been seen.
        .onDisappear { coordinator.supersededSeen() }
    }

    private func introSection(_ text: String) -> some View {
        Section {
            Text(text)
        }
    }

    private var identitySection: some View {
        Section {
            LabeledContent("Angemeldet als", value: account.email ?? String(localized: "Apple-Konto"))
        }
    }

    private var syncSection: some View {
        Section {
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
            let notes = coordinator.problems + SyncCoordinator.supersededNote(coordinator.superseded)
            ForEach(notes, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Abgleich")
        } footer: {
            if !automaticSync {
                Text("Änderungen werden nur übertragen, wenn du auf „Jetzt abgleichen“ tippst.")
            }
        }
    }

    @ViewBuilder
    private var sharingNoticeSection: some View {
        let noted = areas.filter { sharing.notice(for: $0.id) != nil }
        if !noted.isEmpty {
            Section {
                ForEach(noted) { area in
                    AreaSharingNotice(household: area.id, area: area.name)
                }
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
                Text(Self.signOutAlertText)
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
                    Text("Entfernt werden von diesem Gerät: \(group?.contentsSummary ?? String(localized: "keine Einträge")). Das lässt sich nicht rückgängig machen.")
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
                Text("Lädt alle Bereiche in das Supabase-Projekt. Nur mit Testdaten verwenden.")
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
