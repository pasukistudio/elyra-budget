// Account feature: built where ACCOUNT is set (see the project settings).
#if ACCOUNT
import Observation
import SwiftUI

/// Which hint about the switch the app shows.
enum AccountSwitchHint: Equatable {
    case none
    /// Switched during this launch.
    case restart
    /// Switched and signed out: nothing syncs.
    case signedOut
    case pending(String)

    init(
        stage: SwitchStage,
        completed: Bool,
        iCloudEnded: Bool,
        waitsForRestart: Bool,
        isSignedOut: Bool,
        accountOnly: Bool = false
    ) {
        if accountOnly && !completed {
            // Never used iCloud: nothing to switch.
            self = .none
        } else if completed && waitsForRestart {
            self = .restart
        } else if completed {
            self = isSignedOut ? .signedOut : .none
        } else if stage == .off {
            self = .none
        } else if !stage.offersAssistant {
            self = .pending("Der Abgleich wird bald umgestellt")
        } else if iCloudEnded {
            // After deleting the account, iCloud stays off as well.
            self = .pending("Nichts wird abgeglichen – neu auf ein Konto umstellen")
        } else {
            self = .pending("Jetzt auf das neue Konto umstellen")
        }
    }
}

/// What the hints need to know. Updates when the stored values change.
@MainActor
private struct SwitchStatus: DynamicProperty {
    @AppStorage(SwitchStage.overrideKey) private var raw = SwitchStage.standard.rawValue
    @AppStorage(SwitchStage.completedKey) private var completed = false
    @AppStorage(SwitchStage.iCloudEndedKey) private var iCloudEnded = false
    @AppStorage(SwitchStage.accountOnlyKey) private var accountOnly = false

    var stage: SwitchStage { SwitchStage(rawValue: raw) ?? .off }

    var hint: AccountSwitchHint {
        AccountSwitchHint(
            stage: stage,
            completed: completed,
            iCloudEnded: iCloudEnded,
            waitsForRestart: SyncCoordinator.shared.waitsForRestart,
            // Only asked where it matters, so others never touch the account.
            isSignedOut: completed && BackendSession.shared.isSignedOut,
            accountOnly: accountOnly
        )
    }
}

/// Until the next launch the account does not sync yet.
struct AccountSwitchRestartHint {
    static let text = "Schließe die App einmal ganz und öffne sie neu. Erst dann gleicht sie über dein Konto ab."
}

private struct SwitchSheet: ViewModifier {
    let stage: SwitchStage
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            if stage.offersAssistant {
                MigrationAssistantView()
            } else {
                AccountSwitchPageView(stage: stage, startAssistant: nil)
            }
        }
    }
}

/// Small permanent hint on the overview until the switch is done, and again
/// while someone who switched is signed out.
struct AccountSwitchCard: View {
    private var status = SwitchStatus()
    @State private var showing = false
    @State private var showingAccount = false

    var body: some View {
        // One place for both, so signing in, which ends the hint, does not
        // close the sheet it happens in.
        if showingAccount || status.hint == .signedOut {
            card
        } else {
            otherHint
        }
    }

    @ViewBuilder
    private var otherHint: some View {
        switch status.hint {
        case .none, .signedOut:
            EmptyView()
        case .restart:
            Label(AccountSwitchRestartHint.text, systemImage: "arrow.clockwise.circle.fill")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        case .pending(let summary):
            Button {
                showing = true
            } label: {
                row {
                    Label(summary, systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .buttonStyle(.plain)
            .modifier(SwitchSheet(stage: status.stage, isPresented: $showing))
        }
    }

    private var card: some View {
        Button {
            showingAccount = true
        } label: {
            row {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Abgemeldet – nichts wird abgeglichen")
                            .font(.headline)
                        Text("Änderungen bleiben auf diesem Gerät. Tippe zum Anmelden.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingAccount) {
            NavigationStack {
                AccountView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Fertig") { showingAccount = false }
                        }
                    }
            }
        }
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 12) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct AccountSwitchSettingsSection: View {
    private var status = SwitchStatus()
    @State private var showing = false

    var body: some View {
        switch status.hint {
        case .restart:
            Section("Umstellung") {
                Label(AccountSwitchRestartHint.text, systemImage: "arrow.clockwise.circle.fill")
            }
        case .pending(let summary):
            Section("Umstellung") {
                Button {
                    showing = true
                } label: {
                    Label(summary, systemImage: "arrow.triangle.2.circlepath")
                }
                .modifier(SwitchSheet(stage: status.stage, isPresented: $showing))
            }
        case .none, .signedOut:
            // The account row at the top of the settings says it.
            EmptyView()
        }
    }
}

#if DEBUG
struct SwitchStagePicker: View {
    @AppStorage(SwitchStage.overrideKey) private var raw = SwitchStage.standard.rawValue

    var body: some View {
        Picker("Umstellung testen", selection: Binding(
            get: { raw },
            set: { value in
                // A new stage shows its page again.
                UserDefaults.standard.removeObject(forKey: SwitchStage.introSeenKey)
                UserDefaults.standard.removeObject(forKey: SwitchStage.reminderSeenKey)
                raw = value
            }
        )) {
            ForEach(SwitchStage.allCases) { stage in
                Text(stage.title).tag(stage.rawValue)
            }
        }
    }
}
#endif

/// The full page: why, until when, and the two ways on.
struct AccountSwitchPageView: View {
    let stage: SwitchStage
    let startAssistant: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(.tint)
                    Text("Der Abgleich zieht um")
                        .font(.title.bold())
                    Text("Elyra Budget gleicht künftig nicht mehr über iCloud ab, sondern über ein eigenes Konto. So funktioniert das Teilen zuverlässiger und später auch mit Android.")
                    Label(schedule, systemImage: "calendar")
                    Label("Deine Daten werden kopiert. Vorher legt die App eine Sicherung an.", systemImage: "checkmark.shield")
                    Label("Gemeinsamer Haushalt oder mehrere Geräte: Änderungen kommen erst wieder an, wenn alle umgestellt haben.", systemImage: "person.2")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if let startAssistant {
                        Button {
                            startAssistant()
                        } label: {
                            Text("Jetzt umstellen").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                    Button(startAssistant == nil ? "Verstanden" : "Später") {
                        dismiss()
                    }
                    .controlSize(.large)
                }
                .padding()
                .background(.regularMaterial)
            }
        }
    }

    private var schedule: String {
        guard stage.offersAssistant else {
            return "Du musst noch nichts tun. Die App sagt dir Bescheid, sobald es losgeht."
        }
        if stage == .completion {
            return "Der alte Abgleich ist beendet. Du kannst jederzeit umstellen."
        }
        if let deadline = SwitchStage.releaseDeadline {
            return "Umstellen bis \(deadline.formatted(date: .long, time: .omitted))."
        }
        return "Der alte Abgleich läuft noch eine Woche."
    }
}

/// Whether the page about the switch or the assistant is on screen, so that
/// the "What's new" page waits for it instead of appearing on top.
@MainActor
@Observable
final class SwitchPagePresentation {
    static let shared = SwitchPagePresentation()
    var isActive = false

    /// The page is still to come: not seen yet, and the switch is running.
    static func isDue(introSeen: Bool, reminderSeen: Bool, defaults: UserDefaults = .standard) -> Bool {
        SwitchStage.current(defaults).page(
            completed: SwitchStage.isCompleted,
            introSeen: introSeen,
            reminderSeen: reminderSeen,
            deadline: SwitchStage.releaseDeadline,
            accountOnly: SwitchStage.isAccountOnly(defaults)
        ) != nil
    }
}

private struct AccountSwitchPageModifier: ViewModifier {
    let ready: Bool

    @State private var page: SwitchPage?
    @State private var assistantRequested = false
    @State private var showingAssistant = false

    private var isBusy: Bool { page != nil || assistantRequested || showingAssistant }

    func body(content: Content) -> some View {
        content
            .onChange(of: isBusy) { _, busy in
                SwitchPagePresentation.shared.isActive = busy
            }
            .task(id: ready) {
                guard ready else { return }
                let defaults = UserDefaults.standard
                page = SwitchStage.current().page(
                    completed: SwitchStage.isCompleted,
                    introSeen: defaults.bool(forKey: SwitchStage.introSeenKey),
                    reminderSeen: defaults.bool(forKey: SwitchStage.reminderSeenKey),
                    deadline: SwitchStage.releaseDeadline,
                    accountOnly: SwitchStage.isAccountOnly()
                )
            }
            .sheet(item: $page, onDismiss: {
                showingAssistant = assistantRequested
                assistantRequested = false
            }) { shown in
                let stage = SwitchStage.current()
                AccountSwitchPageView(
                    stage: stage,
                    startAssistant: stage.offersAssistant ? {
                        assistantRequested = true
                        page = nil
                    } : nil
                )
                .onAppear {
                    UserDefaults.standard.set(true, forKey: SwitchStage.introSeenKey)
                    if shown == .reminder {
                        UserDefaults.standard.set(true, forKey: SwitchStage.reminderSeenKey)
                    }
                }
            }
            .sheet(isPresented: $showingAssistant) {
                MigrationAssistantView()
            }
    }
}

extension View {
    func accountSwitchPage(ready: Bool) -> some View {
        modifier(AccountSwitchPageModifier(ready: ready))
    }
}
#endif
