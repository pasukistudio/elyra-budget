import AppIntents
import UIKit

/// "Log expense" for the Shortcuts app, made for the Wallet transaction
/// automation. It only notes the payment, also while the iPhone is locked; the
/// app then shows a filled-in booking and never saves it by itself.
/// All values are optional: Wallet does not always deliver each of them.
/// Nonisolated without saying so: AppIntent is Sendable, so the compiler infers
/// it, and an explicit `nonisolated` would also cover the parameter storage.
struct LogExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Ausgabe erfassen"
    static let description = IntentDescription(
        "Merkt die Zahlung vor. Beim nächsten Öffnen der App speicherst du sie selbst."
    )
    /// iOS cannot open the app from an automation on a locked iPhone.
    static let openAppWhenRun = false

    /// Text, so that "12,50 €" arrives with its currency.
    @Parameter(title: "Betrag")
    var amount: String?

    @Parameter(title: "Händler")
    var merchant: String?

    @Parameter(title: "Karte")
    var card: String?

    @Parameter(title: "Datum")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Ausgabe über \(\.$amount) bei \(\.$merchant) erfassen") {
            \.$card
            \.$date
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let entry = PaymentQueue.Entry(amountText: amount, merchant: merchant, cardName: card, date: date)
        if try (PaymentInbox.override ?? .shared).record(entry) {
            await PaymentNotification.post(entry, appIsActive: UIApplication.shared.applicationState == .active)
        }
        return .result(dialog: "Zahlung vorgemerkt. Öffne Elyra Budget, um sie zu speichern.")
    }
}

nonisolated struct ElyraBudgetShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogExpenseIntent(),
            phrases: [
                "Ausgabe in \(.applicationName) erfassen",
                "Neue Ausgabe in \(.applicationName)"
            ],
            shortTitle: "Ausgabe erfassen",
            systemImageName: "creditcard"
        )
    }
}
