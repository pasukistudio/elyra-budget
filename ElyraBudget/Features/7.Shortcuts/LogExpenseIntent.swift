import AppIntents
import Foundation

/// "Log expense" for the Shortcuts app, made for the Wallet transaction
/// automation. It only opens a filled-in booking and never saves by itself.
/// All values are optional: Wallet does not always deliver each of them.
nonisolated struct LogExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Ausgabe erfassen"
    static let description = IntentDescription(
        "Öffnet eine vorausgefüllte Buchung. Gespeichert wird erst, wenn du sie selbst speicherst."
    )
    static let openAppWhenRun = true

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
    func perform() async throws -> some IntentResult {
        (PaymentInbox.override ?? .shared).add(
            PaymentPrefill(amountText: amount, merchant: merchant, cardName: card, date: date)
        )
        return .result()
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
