import SwiftUI

/// What an update brought, shown once to people who already use the app.
enum WhatsNew {
    /// The version the list below describes. Change both together; builds
    /// without anything new to tell keep it, so the page does not come back.
    static let version = "1.7.4"
    static let seenKey = "elyraBudget.whatsNew.seenVersion"

    struct Item: Identifiable {
        let systemImage: String
        let title: String
        let text: String

        var id: String { title }
    }

    static let items = [
        Item(
            systemImage: "calendar.badge.checkmark",
            title: String(localized: "Limit je Monat"),
            text: String(localized: "Änderst du das Limit eines Budgets, gilt es ab dem laufenden Monat. Frühere Monate behalten ihres.")
        ),
        Item(
            systemImage: "applewatch",
            title: String(localized: "Apple Watch"),
            text: String(localized: "Buchungen von der Uhr gleicht das iPhone auch bei geschlossener App mit deinem Konto ab. Fällige automatische Buchungen sind eingerechnet, und nichts wird doppelt gebucht.")
        ),
        Item(
            systemImage: "person.2.fill",
            title: String(localized: "Konto und geteilte Bereiche"),
            text: String(localized: "Abmelden gilt nur noch für dieses Gerät. Fehler beim Beitreten, Verlassen und beim Kontowechsel sind behoben, durch die Einträge fehlen konnten.")
        ),
        Item(
            systemImage: "externaldrive.fill",
            title: String(localized: "Sicherungen"),
            text: String(localized: "Beim Einspielen bleiben Belege erhalten, auch inzwischen Gelöschtes kommt zurück, und ältere Sicherungen lassen sich wieder lesen.")
        ),
        Item(
            systemImage: "arrow.uturn.backward",
            title: String(localized: "Rückgängig und Verwerfen"),
            text: String(localized: "„Rückgängig“ gibt es jetzt auch beim Löschen aus der Buchungsliste und aus einem Budget. Vor dem Verwerfen einer vorgemerkten Zahlung oder eines geteilten Belegs fragt die App nach.")
        ),
        Item(
            systemImage: "banknote.fill",
            title: String(localized: "Sparziele"),
            text: String(localized: "Ein Sparplan bucht ausgelassene Termine nicht mehr nachträglich, Auszahlungen bleiben mit dem Sparziel verbunden, und neue Ziele aus der Einführung sparen monatlich.")
        ),
        Item(
            systemImage: "calendar",
            title: String(localized: "Tage und Mitteilungen"),
            text: String(localized: "Automatische Buchungen erscheinen auch in anderen Zeitzonen am Tag ihrer Fälligkeit. Mitteilungen beachten Monatsgrenze, Ruhezeit und Währung besser.")
        ),
        Item(
            systemImage: "doc.richtext",
            title: String(localized: "Export und Import"),
            text: String(localized: "Im PDF fehlen Titel und Buchungen nicht mehr, und alles steht in Spalten. Der CSV-Import zeigt vorher, in welchen Bereich er bucht.")
        ),
        Item(
            systemImage: "textformat.size",
            title: String(localized: "Eingabe und große Schrift"),
            text: String(localized: "Der Cursor springt nicht mehr ungefragt ins Betragsfeld. Einführung, Sparen und Kalender bleiben auch bei großer Schrift lesbar.")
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
                // The list scrolls behind the button, not through it.
                .background(.background)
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
                // Not behind a payment's editor.
                while PaymentInbox.shared.isBusy || InvitationInbox.shared.isBusy, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(600))
                }
                if !Task.isCancelled { showing = true }
            }
    }
}
