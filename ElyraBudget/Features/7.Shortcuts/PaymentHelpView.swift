import SwiftUI
import UserNotifications

/// How to set up the Wallet automation in the Shortcuts app. No app can create
/// it or choose the trigger and card, so the button only gets the person there.
struct PaymentHelpView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var permission: NotificationPermission = .unknown

    var body: some View {
        Form {
            Section {
                Text("Nach dem Bezahlen mit Apple Pay merkt sich Elyra Budget die Zahlung, auch bei gesperrtem iPhone. Beim nächsten Öffnen der App ist die Buchung ausgefüllt. Du wählst Budget und Bereich und speicherst sie selbst.")
            }

            Section {
                openButton
            } footer: {
                Text("Eine App darf die Automation nicht selbst anlegen. Trigger, Karte und Werte wählst du in „Kurzbefehle“.")
            }

            notificationSection

            Section("Einrichten") {
                step(1, "Lege in „Kurzbefehle“ eine Automation mit dem Wallet-Trigger „Transaktion“ an und wähle deine Karte. Er heißt dann „Wenn … angetippt wird“.")
                step(2, "Aufgeklappt lässt du „Jede Kategorie“, „Jeder Händler“ und „Aktiviert“ so. „Benachrichtigen“ kann aus bleiben. Ältere iOS-Versionen fragen stattdessen nach „Sofort ausführen“.")
                step(3, "Füge die Aktion „Ausgabe erfassen“ von Elyra Budget hinzu. Sie lautet „Ausgabe über Betrag bei Händler erfassen“.")
                step(4, "Tippe auf das Feld „Betrag“ und wähle „Kurzbefehleingabe“.")
                step(5, "Tippe auf die eingesetzte Variable und stelle „Typ“ auf „Transaktion“. Steht dort „Währungsbetrag“, gibt es keinen Händler zur Auswahl.")
                step(6, "Wähle in derselben Liste „Betrag“.")
                step(7, "Mache beim Feld „Händler“ dasselbe und wähle dort „Händler“.")
            }

            Section("Gut zu wissen") {
                Text("„Karte“ und „Datum“ dürfen leer bleiben.")
                Text("Die Zeile oben, die „Apps und 18 weitere von Nirgendwo“ erhält, ist normal.")
                Text("Zahlungen mit der Plastikkarte erkennt die Wallet nicht. Fehlt ein Wert, ergänzt du ihn in der Buchung.")
                Text("Die Bezeichnungen in der App „Kurzbefehle“ können je nach iOS-Version abweichen.")
            }
        }
        .navigationTitle("Apple-Pay-Zahlungen")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshPermission() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshPermission() } }
        }
    }

    /// The only place that asks for this: the action itself cannot.
    @ViewBuilder
    private var notificationSection: some View {
        if permission == .notAsked || permission == .denied {
            Section {
                if permission == .notAsked {
                    Button("Benachrichtigungen erlauben") {
                        Task {
                            _ = await FixedCostNotificationScheduler.requestAuthorizationIfNeeded()
                            await refreshPermission()
                        }
                    }
                } else if let url = NotificationPermission.settingsURL {
                    Button("Einstellungen öffnen") { openURL(url) }
                }
            } footer: {
                Text("Mit Benachrichtigungen meldet sich Elyra Budget, sobald eine Zahlung vorgemerkt ist. Ohne sie wird trotzdem vorgemerkt.")
            }
        }
    }

    private func refreshPermission() async {
        permission = NotificationPermission(
            await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        )
    }

    /// Since iOS 27 the trigger sits in the shortcut itself, so a new one is
    /// the closest place. Before, automations have their own tab, which no
    /// link reaches.
    @ViewBuilder
    private var openButton: some View {
        if #available(iOS 27, *) {
            link("Neuen Kurzbefehl anlegen", url: "shortcuts://create-shortcut")
        } else {
            link("Kurzbefehle öffnen", url: "shortcuts://")
        }
    }

    @ViewBuilder
    private func link(_ title: LocalizedStringKey, url: String) -> some View {
        if let url = URL(string: url) {
            Link(destination: url) {
                Label(title, systemImage: "arrow.up.forward.app")
            }
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle.fill")
        }
    }
}
