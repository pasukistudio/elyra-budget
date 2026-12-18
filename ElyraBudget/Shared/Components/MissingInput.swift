import Foundation

/// Says why "Speichern" is still grey.
enum MissingInput {
    /// What the name field of the editor is called.
    enum Field {
        /// Bookings.
        case description
        /// Fixed costs and installment plans.
        case label
    }

    static func hint(title: String, amount: Decimal, field: Field = .description) -> String? {
        let missingAmount = amount <= 0
        let missingTitle = title.isEmpty
        switch (missingAmount, missingTitle, field) {
        case (true, true, .description): return String(localized: "Zum Speichern fehlt noch: Betrag und Beschreibung")
        case (true, true, .label): return String(localized: "Zum Speichern fehlt noch: Betrag und Bezeichnung")
        case (true, false, _): return String(localized: "Zum Speichern fehlt noch: Betrag")
        case (false, true, .description): return String(localized: "Zum Speichern fehlt noch: Beschreibung")
        case (false, true, .label): return String(localized: "Zum Speichern fehlt noch: Bezeichnung")
        case (false, false, _): return nil
        }
    }
}
