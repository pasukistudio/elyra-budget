// Not released yet: available in debug builds only.
#if DEBUG
import SwiftUI

/// What the hints need to know. Updates when the stored values change.
private struct SwitchStatus: DynamicProperty {
    @AppStorage(SwitchStage.overrideKey) private var raw = SwitchStage.off.rawValue
    @AppStorage(SwitchStage.completedKey) var completed = false

    var stage: SwitchStage { SwitchStage(rawValue: raw) ?? .off }
    var isPending: Bool { stage != .off && !completed }

    var summary: String {
        stage.offersAssistant
            ? "Jetzt auf das neue Konto umstellen"
            : "Der Abgleich wird bald umgestellt"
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

/// Small permanent hint on the overview until the switch is done.
struct AccountSwitchCard: View {
    private var status = SwitchStatus()
    @State private var showing = false

    var body: some View {
        if status.completed, SyncCoordinator.shared.waitsForRestart {
            Label(AccountSwitchRestartHint.text, systemImage: "arrow.clockwise.circle.fill")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else if status.isPending {
            Button {
                showing = true
            } label: {
                HStack(spacing: 12) {
                    Label(status.summary, systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .modifier(SwitchSheet(stage: status.stage, isPresented: $showing))
        }
    }
}

struct AccountSwitchSettingsSection: View {
    private var status = SwitchStatus()
    @State private var showing = false

    var body: some View {
        if status.completed, SyncCoordinator.shared.waitsForRestart {
            Section("Umstellung") {
                Label(AccountSwitchRestartHint.text, systemImage: "arrow.clockwise.circle.fill")
            }
        } else if status.isPending {
            Section("Umstellung") {
                Button {
                    showing = true
                } label: {
                    Label(status.summary, systemImage: "arrow.triangle.2.circlepath")
                }
                .modifier(SwitchSheet(stage: status.stage, isPresented: $showing))
            }
        }
    }
}

struct SwitchStagePicker: View {
    @AppStorage(SwitchStage.overrideKey) private var raw = SwitchStage.off.rawValue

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

private struct AccountSwitchPageModifier: ViewModifier {
    let ready: Bool

    @State private var page: SwitchPage?
    @State private var assistantRequested = false
    @State private var showingAssistant = false

    func body(content: Content) -> some View {
        content
            .task(id: ready) {
                guard ready else { return }
                let defaults = UserDefaults.standard
                page = SwitchStage.current().page(
                    completed: SwitchStage.isCompleted,
                    introSeen: defaults.bool(forKey: SwitchStage.introSeenKey),
                    reminderSeen: defaults.bool(forKey: SwitchStage.reminderSeenKey),
                    deadline: SwitchStage.releaseDeadline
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
