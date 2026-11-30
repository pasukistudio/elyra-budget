// Not released yet: available in debug builds only.
#if DEBUG
import Supabase
import SwiftData
import SwiftUI

/// Leads through the switch, one step per screen.
struct MigrationAssistantView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(ProAccessManager.self) private var proAccess
    @Query(sort: \BudgetGroup.name) private var groups: [BudgetGroup]

    @State private var model: MigrationModel?
    @State private var account = AccountService()
    @State private var joinCode = ""
    @State private var invitation: (area: String, code: String)?
    @State private var showingUpgrade = false

    var body: some View {
        NavigationStack {
            Form {
                if let model {
                    content(model)
                    if let message = model.errorMessage ?? account.errorMessage {
                        Section {
                            Text(message).foregroundStyle(.red)
                        }
                    }
                }
            }
            .disabled(model?.isWorking == true || account.isWorking)
            .navigationTitle("Umstellung")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isDone ? "Fertig" : "Schließen") { dismiss() }
                }
            }
            .sheet(isPresented: $showingUpgrade) {
                ProUpgradeView(feature: "Geteilte Budgetbereiche")
            }
        }
        // Closing in the middle of the upload would hide the result.
        .interactiveDismissDisabled(model?.isWorking == true)
        .task {
            if model == nil { model = makeModel() }
            await account.observeSession()
        }
        .onChange(of: account.isSignedIn) { _, signedIn in
            if signedIn { model?.didSignIn() }
        }
    }

    private var isDone: Bool {
        if case .done = model?.step { return true }
        return false
    }

    private func makeModel() -> MigrationModel {
        func store() throws -> SyncStateStore {
            guard let user = BackendClient.shared.auth.currentUser?.id else {
                throw AuthError.sessionMissing
            }
            return SyncStateStore(user: user)
        }
        return MigrationModel(context: modelContext, dependencies: .init(
            backend: SupabaseSyncBackend(),
            loadState: { try store().load() },
            saveState: { try store().save($0) },
            join: { try await HouseholdInvitation.accept($0) },
            backupDirectory: URL.documentsDirectory.appending(path: "Sicherungen"),
            defaults: .standard
        ))
    }

    @ViewBuilder
    private func content(_ model: MigrationModel) -> some View {
        switch model.step {
        case .intro:
            Section("Was passiert") {
                Label("Deine Daten werden in dein Konto kopiert. Auf dem Gerät und in iCloud wird nichts gelöscht.", systemImage: "doc.on.doc")
                Label("Gespeichert wird in der EU (Frankfurt).", systemImage: "globe.europe.africa")
                Label("Vorher sichert die App deine Daten selbst.", systemImage: "externaldrive.badge.checkmark")
                Link("Datenschutz", destination: URL(string: "https://pasukistudio.de/datenschutz/")!)
            }
            Section {
                Button("Los geht's") { model.start() }
            }

        case .situation:
            Section("Was trifft zu?") {
                Picker("Was trifft zu?", selection: Binding(
                    get: { model.situation },
                    set: { model.situation = $0 }
                )) {
                    ForEach(MigrationSituation.allCases) { situation in
                        Text(situation.title).tag(situation)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if model.situation == .invited {
                Section {
                    Text("Warte, bis die andere Person umgestellt und dir einen Einladungscode geschickt hat.")
                }
            }
            Section {
                Button("Weiter") { model.chooseSituation(signedIn: account.isSignedIn) }
            }

        case .signIn:
            Section {
                Text(model.situation == .moreDevices
                    ? "Melde dich an. Nimm auf allen deinen Geräten dasselbe Konto."
                    : "Melde dich an. Daraus entsteht dein Konto.")
            }
            SignInSections(account: account)

        case .backup:
            Section {
                Text("Als Nächstes sichert die App deine Daten, prüft sie und überträgt sie. Lass sie dabei geöffnet.")
                Button(model.isWorking ? "Läuft …" : "Sichern und übertragen") {
                    Task { await model.backUpAndCheck() }
                }
            }

        case .join:
            Section {
                TextField("Einladungscode", text: $joinCode)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif
                Button("Beitreten und übertragen") {
                    Task { await model.join(code: joinCode) }
                }
                .disabled(HouseholdInvitation.normalize(joinCode).count != 12)
                Button("Ich bin schon beigetreten") {
                    Task { await model.skipJoin() }
                }
            } header: {
                Text("Gemeinsamer Haushalt")
            }

        case .review(let entries):
            Section {
                ForEach(entries) { entry in
                    Text(entry.title).font(.footnote)
                }
            } header: {
                Text("Nur auf diesem Gerät")
            } footer: {
                Text("Diese Einträge fehlen im Konto. Vielleicht wurden sie auf einem anderen Gerät gelöscht.")
            }
            Section {
                Button("Auch übertragen") {
                    Task { await model.resolve(upload: true) }
                }
                Button("Nur auf diesem Gerät lassen") {
                    Task { await model.resolve(upload: false) }
                }
            }

        case .transfer:
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Wird übertragen und nachgezählt …")
                }
            }

        case .done(let counts):
            Section {
                Label("Umgestellt", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Im Konto: \(counts.transactions) Buchungen, \(counts.budgets) Budgets, \(counts.fixedCosts) Fixkosten, \(counts.savingsGoals) Sparziele.")
            }
            nextSteps(model.situation)
            backupSection(model)

        case .failed(let problems):
            Section {
                ForEach(problems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Noch nicht umgestellt")
            } footer: {
                Text("Auf deinem Gerät bleibt alles, wie es war. Du kannst es jederzeit erneut versuchen.")
            }
            Section {
                Button("Erneut versuchen") { model.retry() }
                Link("Hilfe per E-Mail", destination: URL(string: "mailto:support@pasukistudio.de?subject=Elyra%20Budget%20Umstellung")!)
            }
            backupSection(model)
        }
    }

    @ViewBuilder
    private func nextSteps(_ situation: MigrationSituation) -> some View {
        switch situation {
        case .oneDevice, .invited:
            EmptyView()
        case .moreDevices:
            Section("Als Nächstes") {
                Text("Auf dem anderen Gerät: App aktualisieren, Umstellung öffnen und mit demselben Konto anmelden.")
            }
        case .sharedOwner:
            Section {
                ForEach(groups) { group in
                    Button("Einladen zu „\(group.name)“") { invite(to: group) }
                }
                if let invitation {
                    LabeledContent("Code für \(invitation.area)") {
                        Text(invitation.code)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                    }
                    ShareLink(
                        "Einladung verschicken",
                        item: "Elyra Budget ist umgestellt. Aktualisiere die App, öffne die Umstellung, wähle „Ich wurde eingeladen“ und gib diesen Code ein: \(invitation.code)"
                    )
                }
            } header: {
                Text("Als Nächstes: einladen")
            } footer: {
                Text("Ein Code gilt sieben Tage und für eine Person. Bis die andere Person umgestellt hat, seht ihr eure Änderungen nicht.")
            }
        }
    }

    @ViewBuilder
    private func backupSection(_ model: MigrationModel) -> some View {
        if let url = model.backupURL {
            Section {
                ShareLink("Sicherung speichern", item: url)
            } footer: {
                Text("Die App hat vor der Übertragung eine Sicherung angelegt.")
            }
        }
    }

    private func invite(to group: BudgetGroup) {
        guard proAccess.hasPro else {
            showingUpgrade = true
            return
        }
        Task {
            if let code = await account.invite(to: group, context: modelContext) {
                invitation = (group.name, code)
            }
        }
    }
}
#endif
