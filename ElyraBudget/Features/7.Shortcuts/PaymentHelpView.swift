import SwiftUI

/// How to set up the Wallet automation in the Shortcuts app.
struct PaymentHelpView: View {
    var body: some View {
        Form {
            Section {
                Text("Nach dem Bezahlen mit Apple Pay kann Elyra Budget die Buchung ausgefüllt öffnen. Du wählst Budget und Bereich und speicherst sie selbst.")
            }

            Section("Einrichten") {
                step(1, "Öffne die App „Kurzbefehle“ und tippe auf „Automation“.")
                step(2, "Lege eine neue Automation an und wähle den Trigger „Transaktion“ (je nach iOS-Version „Wallet“).")
                step(3, "Wähle die Karten aus, mit denen du bezahlst. Soll nicht jedes Mal nachgefragt werden, wähle „Sofort ausführen“.")
                step(4, "Füge die Aktion „Ausgabe erfassen“ von Elyra Budget hinzu.")
                step(5, "Tippe in der Aktion auf „Betrag“, wähle die Kurzbefehleingabe und darin den Betrag. Mache bei „Händler“ dasselbe.")
            }

            Section {
                Link(destination: URL(string: "shortcuts://")!) {
                    Label("Kurzbefehle öffnen", systemImage: "arrow.up.forward.app")
                }
            } footer: {
                Text("Zahlungen mit der Plastikkarte erkennt die Wallet nicht. Fehlt ein Wert, ergänzt du ihn in der Buchung. Die Bezeichnungen in der App „Kurzbefehle“ können je nach iOS-Version abweichen.")
            }
        }
        .navigationTitle("Apple-Pay-Zahlungen")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle.fill")
        }
    }
}
