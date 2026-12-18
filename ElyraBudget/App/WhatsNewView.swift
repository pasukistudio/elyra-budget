import SwiftUI

/// What an update brought, shown once to people who already use the app.
enum WhatsNew {
    /// The version the list below describes. Change both together; builds
    /// without anything new to tell keep it, so the page does not come back.
    static let version = "1.7.0"
    static let seenKey = "elyraBudget.whatsNew.seenVersion"

    struct Item: Identifiable {
        let systemImage: String
        let title: String
        let text: String

        var id: String { title }
    }

    static let items = [
        Item(
            systemImage: "paintbrush.fill",
            title: String(localized: "Neues Design"),
            text: String(localized: "Neue Karten, große Titel und bei jedem Budget eine Farbe, die den Stand zeigt. Deine Daten bleiben, wie sie sind.")
        ),
        Item(
            systemImage: "plus.circle.fill",
            title: String(localized: "Planen und Plus"),
            text: String(localized: "Sparen und Fixkosten findest du jetzt unter „Planen“. Neues legst du über das Plus an, die Einstellungen öffnest du oben rechts.")
        ),
        Item(
            systemImage: "calendar",
            title: String(localized: "Tag und Kalender"),
            text: String(localized: "Über das Kalendersymbol wählst du einen Tag und siehst seine Buchungen. Mit Monatsbudget auch, was dir an dem Tag noch bleibt.")
        ),
        Item(
            systemImage: "magnifyingglass",
            title: String(localized: "Suche über alle Monate"),
            text: String(localized: "Die Suche in den Buchungen findet jetzt auch ältere und künftige Einträge.")
        ),
        Item(
            systemImage: "arrow.uturn.backward",
            title: String(localized: "Buchen rückgängig machen"),
            text: String(localized: "Fixkosten aus Versehen gebucht? Direkt danach nimmst du das mit „Rückgängig“ zurück.")
        ),
        Item(
            systemImage: "applewatch",
            title: String(localized: "Neue Apple Watch App"),
            text: String(localized: "Neues Design und die Komplikation „Ausgabe“ zum schnellen Erfassen. Mit Monatsbudget siehst du auch, was dir je Resttag bleibt.")
        ),
        Item(
            systemImage: "creditcard.fill",
            title: String(localized: "Apple-Pay-Zahlungen"),
            text: String(localized: "Mit einer Automation in „Kurzbefehle“ öffnet sich nach dem Bezahlen die ausgefüllte Buchung. Die Anleitung steht in den Einstellungen.")
        ),
        Item(
            systemImage: "square.and.arrow.up",
            title: String(localized: "Belege teilen"),
            text: String(localized: "Teile ein PDF oder Foto an Elyra Budget und öffne die App: Erkannte Werte stehen schon in der Buchung. Mit Pro hängt auch der Beleg daran.")
        ),
        Item(
            systemImage: "archivebox.fill",
            title: String(localized: "Budgets archivieren"),
            text: String(localized: "Halte ein Budget gedrückt, um es zu archivieren oder zu löschen. Frühere Monate bleiben, wie sie waren.")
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
                while PaymentInbox.shared.isBusy, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(600))
                }
                if !Task.isCancelled { showing = true }
            }
    }
}
