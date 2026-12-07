import SwiftUI

/// What an update brought, shown once to people who already use the app.
enum WhatsNew {
    /// The version the list below describes. Change both together; builds
    /// without anything new to tell keep it, so the page does not come back.
    static let version = "1.6.3"
    static let seenKey = "elyraBudget.whatsNew.seenVersion"

    struct Item: Identifiable {
        let systemImage: String
        let title: String
        let text: String

        var id: String { title }
    }

    static let items = [
        Item(
            systemImage: "icloud.slash",
            title: "Abgleich über iCloud beendet",
            text: "Der Abgleich über iCloud ist beendet. Deine Daten bleiben auf diesem Gerät. Melde dich mit einem Konto an (Einstellungen › Konto), um sie zu sichern und auf anderen Geräten zu nutzen."
        ),
        Item(
            systemImage: "applewatch",
            title: "Elyra Budget auf der Apple Watch",
            text: "Sieh den Rest deines Monatsbudgets und deine Budgets am Handgelenk und erfasse Ausgaben direkt von der Uhr. Die Uhr ist Teil von Elyra Budget Pro und braucht dein iPhone in der Nähe. Tippe auf den Bereichsnamen, um auf der Uhr einen anderen Bereich zu wählen."
        ),
        Item(
            systemImage: "gauge.with.dots.needle.33percent",
            title: "Rest im Monat auf dem Zifferblatt",
            text: "Die neue Komplikation zeigt auf der Apple Watch, wie viel von deinem Monatsbudget übrig ist. Beim Hinzufügen wählst du je Komplikation „Wie in der Uhr-App“ oder einen festen Bereich. Sie gehört zu Elyra Budget Pro."
        )
    ]

    /// Only for someone who has set the app up before and has not seen it.
    static func shouldShow(seenVersion: String, isSetUp: Bool) -> Bool {
        isSetUp && seenVersion != version
    }

    static func markSeen(_ defaults: UserDefaults = .standard) {
        defaults.set(version, forKey: seenKey)
    }
}

struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(WhatsNew.items) { item in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: item.systemImage)
                                .font(.title2)
                                .foregroundStyle(.tint)
                                .frame(width: 36)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.headline)
                                Text(item.text)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    dismiss()
                } label: {
                    Text("Weiter")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(24)
            }
            .navigationTitle("Neu in Elyra Budget")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
    }
}

/// Presents the page once, when nothing else is in the way.
struct WhatsNewModifier: ViewModifier {
    let ready: Bool
    let isSetUp: Bool
    @AppStorage(WhatsNew.seenKey) private var seenVersion = ""
    @State private var showing = false

    private var isDue: Bool {
        // Test runs start on the overview unless they ask for the page.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-ui-testing-skip-onboarding"),
           !arguments.contains("-ui-testing-whats-new") {
            return false
        }
        return ready && WhatsNew.shouldShow(seenVersion: seenVersion, isSetUp: isSetUp)
    }

    func body(content: Content) -> some View {
        content
            #if DEBUG
            .onAppear {
                // A test run for this page starts as if nothing was seen.
                if ProcessInfo.processInfo.arguments.contains("-ui-testing-whats-new") {
                    seenVersion = ""
                }
            }
            #endif
            .sheet(isPresented: $showing, onDismiss: { seenVersion = WhatsNew.version }) {
                WhatsNewView()
            }
            .task(id: isDue) {
                guard isDue else { return }
                // Let a sheet that is just closing finish first.
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { showing = true }
            }
    }
}
