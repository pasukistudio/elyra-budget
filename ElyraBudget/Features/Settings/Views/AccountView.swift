// Not released yet: available in debug builds only.
#if DEBUG
import AuthenticationServices
import SwiftData
import SwiftUI

struct AccountView: View {
    @State private var account = AccountService()
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ProAccessManager.self) private var proAccess
    @State private var showingUpgrade = false
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BudgetGroup.name) private var groups: [BudgetGroup]
    @AppStorage(SyncCoordinator.automaticKey) private var automaticSync = false
    @State private var coordinator = SyncCoordinator.shared
    @State private var invitation: Invitation?
    @State private var joinCode = ""
    @State private var confirmingDeletion = false
    @State private var check: TransferCheck.Result?

    private struct Invitation {
        let area: String
        let code: String
    }

    private var cleanedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var body: some View {
        Form {
            if account.isSignedIn {
                signedInSection
                syncSection
                sharingSection
                deletionSection
            } else {
                appleSection
                emailSection
            }

            checkSection

            if let message = account.errorMessage {
                Section {
                    Text(message)
                        .foregroundStyle(.red)
                }
            }
        }
        .disabled(account.isWorking)
        .navigationTitle("Konto (Test)")
        .sheet(isPresented: $showingUpgrade) {
            ProUpgradeView(feature: "Geteilte Budgetbereiche")
        }
        .task {
            await account.observeSession()
        }
    }

    private var signedInSection: some View {
        Section {
            LabeledContent("Angemeldet als", value: account.email ?? "Apple-Konto")
            Button("Abmelden", role: .destructive) {
                Task {
                    await account.signOut()
                    codeSent = false
                    code = ""
                }
            }
        }
    }

    private var syncSection: some View {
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
            Text("Abgleich (Test)")
        } footer: {
            Text("Lädt alle Bereiche dieser Test-App in dein Supabase-Projekt. Automatisch heißt: laufend, solange die App offen ist, und beim Verlassen. Nur mit Testdaten verwenden.")
        }
    }

    private var sharingSection: some View {
        Section {
            ForEach(groups) { group in
                Button("Einladen zu „\(group.name)“") {
                    // Inviting needs Pro; joining is free.
                    guard proAccess.hasPro else {
                        showingUpgrade = true
                        return
                    }
                    Task {
                        if let code = await account.invite(to: group, context: modelContext) {
                            invitation = Invitation(area: group.name, code: code)
                        }
                    }
                }
            }
            if let invitation {
                LabeledContent("Code für \(invitation.area)") {
                    Text(invitation.code)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
                ShareLink("Code teilen", item: invitation.code)
            }
            TextField("Einladungscode", text: $joinCode)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                #endif
            Button("Mit Code beitreten") {
                Task {
                    if await account.join(code: joinCode, context: modelContext) {
                        joinCode = ""
                    }
                }
            }
            .disabled(HouseholdInvitation.normalize(joinCode).count != 12)
        } header: {
            Text("Teilen (Test)")
        } footer: {
            Text("Ein Code gilt sieben Tage und für eine Person. Einladen kann nur, wer den Bereich angelegt hat.")
        }
    }

    private var checkSection: some View {
        Section {
            Button("Daten prüfen") {
                do {
                    check = try TransferCheck.run(modelContext)
                } catch {
                    account.errorMessage = error.localizedDescription
                }
            }
            if let check {
                ForEach(check.areas, id: \.name) { area in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(area.name).font(.headline)
                        Text("\(area.transactions) Buchungen (Summe \(area.transactionSum.formatted())), \(area.budgets) Budgets, \(area.fixedCosts) Fixkosten, \(area.savingsGoals) Sparziele, \(area.contributions) Beiträge (Summe \(area.contributionSum.formatted()))")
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
        } header: {
            Text("Vorabprüfung (Test)")
        } footer: {
            Text("Liest nur. Die Zahlen dienen zum Vergleich vor und nach der Übertragung.")
        }
    }

    private var deletionSection: some View {
        Section {
            Button("Konto löschen", role: .destructive) {
                confirmingDeletion = true
            }
        } footer: {
            Text("Löscht dein Konto und deine Bereiche auf dem Server. Geteilte Bereiche gehen an das andere Mitglied. Die Daten auf diesem Gerät bleiben.")
        }
        .alert("Konto wirklich löschen?", isPresented: $confirmingDeletion) {
            Button("Konto löschen", role: .destructive) {
                Task {
                    await account.deleteAccount()
                    invitation = nil
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Das lässt sich nicht rückgängig machen.")
        }
    }

    private var appleSection: some View {
        Section {
            SignInWithAppleButton(.signIn) { request in
                account.prepare(request)
            } onCompletion: { result in
                Task { await account.completeAppleSignIn(result) }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 44)
        }
    }

    private var emailSection: some View {
        Section {
            TextField("E-Mail-Adresse", text: $email)
                .textContentType(.emailAddress)
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                #endif

            if codeSent {
                TextField("Code aus der E-Mail", text: $code)
                    .textContentType(.oneTimeCode)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                Button("Anmelden") {
                    Task { await account.verify(code: code, email: cleanedEmail) }
                }
                .disabled(code.isEmpty)
            }

            Button(codeSent ? "Code erneut senden" : "Code senden") {
                Task { codeSent = await account.sendCode(to: cleanedEmail) }
            }
            .disabled(!cleanedEmail.contains("@"))
        } header: {
            Text("Mit E-Mail")
        }
    }
}
#endif
