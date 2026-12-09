import SwiftUI

/// What an update brought, shown once to people who already use the app.
enum WhatsNew {
    /// The version the list below describes. Change both together; builds
    /// without anything new to tell keep it, so the page does not come back.
    static let version = "1.6.4"
    static let seenKey = "elyraBudget.whatsNew.seenVersion"

    struct Item: Identifiable {
        let systemImage: String
        let title: String
        let text: String

        var id: String { title }
    }

    static let items = [
        Item(
            systemImage: "creditcard",
            title: String(localized: "Ratenzahlungen"),
            text: String(localized: "Lege unter Fixkosten eine Ratenzahlung an. Du siehst, was schon bezahlt ist, was noch offen ist und wann die letzte Rate fällig wird. Halte den Eintrag gedrückt und wähle „Verlauf anzeigen“, um eine Sonderzahlung einzutragen.")
        ),
        Item(
            systemImage: "applewatch",
            title: String(localized: "Apple Watch bleibt aktuell"),
            text: String(localized: "Der neue Stand kommt jetzt auch auf der Uhr an, wenn die App auf iPhone oder Uhr nicht geöffnet ist.")
        ),
        Item(
            systemImage: "icloud.slash",
            title: String(localized: "Abgleich über iCloud beendet"),
            text: String(localized: "Der Abgleich über iCloud ist beendet. Deine Daten bleiben auf diesem Gerät. Melde dich mit einem Konto an (Einstellungen › Konto), um sie zu sichern und auf anderen Geräten zu nutzen.")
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
