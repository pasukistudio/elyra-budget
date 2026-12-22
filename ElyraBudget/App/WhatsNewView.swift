import SwiftUI

/// What an update brought, shown once to people who already use the app.
enum WhatsNew {
    /// The version the list below describes. Change both together; builds
    /// without anything new to tell keep it, so the page does not come back.
    static let version = "1.7.2"
    static let seenKey = "elyraBudget.whatsNew.seenVersion"

    struct Item: Identifiable {
        let systemImage: String
        let title: String
        let text: String

        var id: String { title }
    }

    static let items = [
        Item(
            systemImage: "calendar",
            title: String(localized: "Monat wählen"),
            text: String(localized: "Der Monat steht jetzt unter dem Titel; der Kalender-Knopf oben öffnet alle Monate. Die Wochenleiste ist entfallen, einzelne Tage findest du in den Buchungen unter „Tage“.")
        ),
        Item(
            systemImage: "rectangle.3.group",
            title: String(localized: "Übersicht anpassen"),
            text: String(localized: "Unten auf der Übersicht sortierst du die Karten und blendest aus, was du nicht brauchst.")
        ),
        Item(
            systemImage: "creditcard.fill",
            title: String(localized: "Apple-Pay-Zahlungen"),
            text: String(localized: "Der Kurzbefehl merkt Zahlungen auch bei gesperrtem iPhone vor. Erlaubst du Mitteilungen, sagt die App Bescheid; speichern tust du selbst. Das Vormerken klappt auch, wenn du mit der Apple Watch bezahlst.")
        ),
        Item(
            systemImage: "link",
            title: String(localized: "Einladung per Link"),
            text: String(localized: "Wer eine Einladung in einen Bereich bekommt, tippt einfach auf den Link: Die App öffnet „Bereich beitreten“ mit eingetragenem Code.")
        ),
        Item(
            systemImage: "arrow.uturn.backward",
            title: String(localized: "Löschen und Verwerfen"),
            text: String(localized: "Eine gelöschte Buchung holst du direkt danach mit „Rückgängig“ zurück. Schließt du einen Editor für Buchungen, Budgets, Fixkosten oder Sparziele mit ungespeicherten Änderungen, fragt die App vorher nach.")
        ),
        Item(
            systemImage: "archivebox.fill",
            title: String(localized: "Archivieren statt Beenden"),
            text: String(localized: "Budgets werden jetzt archiviert. Frühere Monate bleiben, wie sie waren; archivierte Budgets findest du im Menü oben im Budgets-Tab.")
        ),
        Item(
            systemImage: "calendar.badge.clock",
            title: String(localized: "Ein Editor für das Monatsbudget"),
            text: String(localized: "Standard und Monatswert stellst du an einer Stelle ein. Bleibt ein Monat leer, gilt der Standard.")
        ),
        Item(
            systemImage: "hand.draw.fill",
            title: String(localized: "Bedienung"),
            text: String(localized: "Budgets sortierst du mit der Liste des iPhones. VoiceOver und große Schrift funktionieren in den Editoren besser, und die Begriffe sind auf iPhone und Uhr gleich.")
        ),
        Item(
            systemImage: "repeat",
            title: String(localized: "Fixkosten und Raten"),
            text: String(localized: "Wird ein Termin übersprungen, stimmen der nächste Termin und die empfohlene Sparrate wieder.")
        ),
        Item(
            systemImage: "applewatch",
            title: String(localized: "Apple Watch"),
            text: String(localized: "„Rückgängig“ meldet jetzt, wenn es nicht klappt. Wartende Ausgaben kannst du wiederholen oder verwerfen, und die Hinweise sind klarer.")
        ),
        Item(
            systemImage: "battery.100percent",
            title: String(localized: "Sparsamer im Hintergrund"),
            text: String(localized: "Der Abgleich zwischen Geräten rechnet im Leerlauf weniger, und die App räumt Belegdateien besser auf.")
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
