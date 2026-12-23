import SwiftData
import SwiftUI

/// Texts around sharing an area through the account.
enum AccountSharingText {
    static func invitation(area: String, code: String) -> String {
        let link = InvitationLink.url(code: code).absoluteString
        // The code stays in the text: for Android, or if the link does not open.
        return String(localized: "Ich lade dich in Elyra Budget zum Bereich „\(area)“ ein: \(link)\nOder tippe in der App unter den Bereichen auf „Bereich beitreten“ und gib diesen Code ein: \(code) (sieben Tage gültig).")
    }

    /// In a pause a member's latest changes cannot be sent before leaving.
    static func leaving(_ area: String, status: SharingStatus?) -> String {
        let base = String(localized: "„\(area)“ wird von diesem iPhone entfernt. Zurück kommst du nur mit einem neuen Einladungscode.")
        guard let status, status.enforced, !status.canSync else { return base }
        return base + " " + String(localized: "Das Teilen pausiert: Was du seit der Pause geändert hast, kommt bei den anderen nicht mehr an.")
    }

    /// The database answers in English and with its own terms.
    static func problem(_ message: String) -> String {
        if message.contains("row-level security") {
            return String(localized: "Einladen kann nur, wer den Bereich verwaltet.")
        }
        // The database functions of this version are not set up yet.
        if message.contains("Could not find the function") {
            return String(localized: "Das kann der Server noch nicht.")
        }
        if message.contains("invitation invalid or expired") {
            return String(localized: "Der Code stimmt nicht oder ist abgelaufen. Lass dir einen neuen geben.")
        }
        return ServerMessage.german(message)
    }
}

/// Who shares the area, inviting others and leaving it.
struct AccountSharingView: View {
    let group: BudgetGroup
    /// The user left; the caller removes the local copy once this is closed.
    let onLeft: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(ProAccessManager.self) private var proAccess
    @State private var account = AccountService()
    @State private var members: [AreaMember] = []
    @State private var code: String?
    @State private var problem: String?
    @State private var isWorking = false
    @State private var removing: AreaMember?
    @State private var handingOver: AreaMember?
    @State private var confirmingLeave = false
    @State private var showingUpgrade = false
    @State private var sharing = SharingStatusStore.shared

    private var me: AreaMember? { members.first(where: \.isMe) }
    /// An area the account does not have yet belongs to whoever shares it.
    private var isOwner: Bool { me?.isOwner ?? true }

    var body: some View {
        NavigationStack {
            Form {
                if !account.isSignedIn {
                    SignInSections(account: account)
                } else {
                    if sharing.notice(for: group.id) != nil {
                        Section { AreaSharingNotice(household: group.id) }
                    }
                    if !members.isEmpty { memberSection }
                    if isOwner {
                        inviteSection
                    } else {
                        Section {
                            Button("Bereich verlassen", role: .destructive) {
                                confirmingLeave = true
                            }
                        } footer: {
                            Text("Der Bereich verschwindet von deinem iPhone. Die anderen behalten alles.")
                        }
                    }
                }

                AccountSharingProblem(message: problem ?? account.errorMessage)
            }
            .disabled(account.isWorking || isWorking)
            .navigationTitle("Teilen")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheetToolbar(cancelTitle: "Fertig")
            .alert(
                "Aus dem Bereich entfernen?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                presenting: removing
            ) { member in
                Button("Entfernen", role: .destructive) {
                    Task { await remove(member) }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { member in
                Text("\(member.title) bekommt keine Änderungen mehr. Was schon auf dem anderen iPhone liegt, bleibt dort.")
            }
            .alert(
                "Bereich übergeben?",
                isPresented: Binding(get: { handingOver != nil }, set: { if !$0 { handingOver = nil } }),
                presenting: handingOver
            ) { member in
                Button("Übergeben") {
                    Task { await handOver(to: member) }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { member in
                Text("\(member.title) verwaltet „\(group.name)“ dann und kann einladen, Mitglieder entfernen und den Bereich für alle löschen. Du bleibst Mitglied und kannst ihn verlassen. Zurück bekommst du die Verwaltung nur, wenn sie dir übergeben wird.")
            }
            .alert("Bereich verlassen?", isPresented: $confirmingLeave) {
                Button("Verlassen", role: .destructive) {
                    Task { await leave() }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text(AccountSharingText.leaving(group.name, status: sharing.statuses[group.id]))
            }
            .sheet(isPresented: $showingUpgrade) {
                ProUpgradeView(feature: String(localized: "Geteilte Bereiche"))
            }
            .task { await account.observeSession() }
            .task(id: account.isSignedIn) { await load() }
        }
    }

    private var memberSection: some View {
        Section("Mitglieder") {
            ForEach(members) { member in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.title)
                        if member.isOwner {
                            Text("Verwaltet den Bereich")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else if let joined = member.joined {
                            Text("Dabei seit \(joined.formatted(date: .long, time: .omitted))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if isOwner, !member.isMe {
                        Menu {
                            Button("Bereich übergeben", systemImage: "arrow.right.circle") {
                                handingOver = member
                            }
                            Button("Entfernen", systemImage: "person.badge.minus", role: .destructive) {
                                removing = member
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("\(member.title) verwalten")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var inviteSection: some View {
        if let code {
            Section {
                Text(code)
                    .font(.title2.monospaced())
                    .frame(maxWidth: .infinity)
                    .textSelection(.enabled)
                ShareLink(item: AccountSharingText.invitation(area: group.name, code: code)) {
                    Label("Einladung verschicken", systemImage: "square.and.arrow.up")
                }
                Button("Code zurückziehen", role: .destructive) {
                    Task {
                        if await account.revokeInvitations(of: group) {
                            self.code = nil
                        }
                    }
                }
            } footer: {
                Text("Der Code gilt sieben Tage und für eine Person. Zurückziehen macht alle noch nicht benutzten Codes dieses Bereichs ungültig.")
            }
        } else {
            Section {
                Text("Wer mit deinem Code beitritt, sieht alles in „\(group.name)“ – Buchungen, Notizen und Belege – und kann es ändern. Alle im Bereich sehen deinen Namen aus den Einstellungen.")
                Button(account.isWorking ? String(localized: "Wird erstellt …") : String(localized: "Einladungscode erstellen")) {
                    // Inviting needs Pro; joining and leaving are free.
                    guard proAccess.hasPro else {
                        showingUpgrade = true
                        return
                    }
                    Task {
                        problem = nil
                        code = await account.invite(to: group, context: modelContext)
                        if account.invitationNeedsPro { showingUpgrade = true }
                        await load()
                    }
                }
            } footer: {
                // Pro on this device, but not (yet) in the account.
                if account.invitationNeedsPro, proAccess.hasPro {
                    Text("Dein Kauf ist noch nicht in deinem Konto angekommen. Tippe auf der Pro-Seite auf „Käufe wiederherstellen“ und versuche es dann noch einmal.")
                }
            }
        }
    }

    private func load() async {
        guard account.isSignedIn else { return }
        do {
            // The sync sends the name the others see here.
            await SyncCoordinator.shared.sync(modelContext)
            members = try await AreaMembers.list(of: group.id)
        } catch {
            problem = ServerMessage.german(error)
        }
        await sharing.refresh(force: true)
    }

    private func remove(_ member: AreaMember) async {
        isWorking = true
        defer { isWorking = false }
        problem = nil
        do {
            try await AreaMembers.remove(member.id, from: group.id)
            code = nil
            await load()
        } catch {
            problem = ServerMessage.german(error)
        }
    }

    private func handOver(to member: AreaMember) async {
        isWorking = true
        defer { isWorking = false }
        problem = nil
        do {
            try await AreaOwnership.handOver(group.id, to: member.id)
            code = nil
            await load()
        } catch {
            problem = ServerMessage.german(error)
        }
    }

    private func leave() async {
        guard let me else { return }
        isWorking = true
        defer { isWorking = false }
        problem = nil
        do {
            // Send what is still unsent before access ends.
            try await AreaMembers.leave(
                me.id,
                area: group.id,
                sync: { await SyncCoordinator.shared.syncAndWait(modelContext, sending: group.id) },
                remove: { try await AreaMembers.remove($0, from: $1) }
            )
            onLeft()
            dismiss()
        } catch {
            problem = ServerMessage.german(error)
        }
    }
}

/// Joins an area someone else shared. Joining is free.
struct AccountJoinView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var account = AccountService()
    @State private var code: String
    private let fromLink: Bool
    /// Name and currency of the area the code leads to, once it is complete.
    @State private var preview: InvitationPreview?

    /// With the code of a link filled in; joining still needs the button.
    init(linkCode: String? = nil) {
        fromLink = linkCode != nil
        _code = State(initialValue: linkCode ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if !account.isSignedIn {
                    if fromLink {
                        Section {
                            Text("Melde dich an, um die Einladung anzunehmen. Der Code bleibt eingetragen.")
                        }
                    }
                    SignInSections(account: account)
                } else {
                    Section {
                        if fromLink {
                            Text("Einladung in einen Bereich annehmen?")
                                .font(.headline)
                        }
                        TextField("Einladungscode", text: $code)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.characters)
                            #endif
                            .submitLabel(.join)
                            .onSubmit { if HouseholdInvitation.normalize(code).count == 12 { join() } }
                        Button(account.isWorking ? String(localized: "Tritt bei …") : String(localized: "Beitreten"), action: join)
                            .disabled(HouseholdInvitation.normalize(code).count != 12)
                    } footer: {
                        Text("Den Code bekommst du von der Person, die den Bereich verwaltet. Alle im Bereich sehen deinen Namen aus den Einstellungen.")
                    }

                    if let preview {
                        Section {
                            LabeledContent("Bereich", value: preview.name)
                            LabeledContent("Währung", value: preview.currencyTitle)
                        } footer: {
                            Text("Alle Beträge in diesem Bereich sind in dieser Währung, unabhängig von deiner eigenen Einstellung.")
                        }
                    }
                }

                AccountSharingProblem(message: account.errorMessage)
            }
            .disabled(account.isWorking)
            .navigationTitle("Bereich beitreten")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
            .task { await account.observeSession() }
            .task(id: HouseholdInvitation.normalize(code)) {
                let complete = HouseholdInvitation.normalize(code)
                guard account.isSignedIn, complete.count == 12 else {
                    preview = nil
                    return
                }
                preview = await HouseholdInvitation.preview(complete)
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.never)
            #endif
        }
    }

    private func join() {
        Task {
            if await account.join(code: code, context: modelContext) {
                dismiss()
            }
        }
    }
}

private struct AccountSharingProblem: View {
    let message: String?

    var body: some View {
        if let message {
            Section {
                Label(AccountSharingText.problem(message), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }
}
