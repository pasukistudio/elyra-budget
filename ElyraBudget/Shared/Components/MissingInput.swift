import Foundation

/// Says why "Speichern" is still grey.
enum MissingInput {
    static func hint(title: String, amount: Decimal) -> String? {
        let missingAmount = amount <= 0
        let missingTitle = title.isEmpty
        switch (missingAmount, missingTitle) {
        case (true, true): return String(localized: "Zum Speichern fehlt noch: Betrag und Beschreibung")
        case (true, false): return String(localized: "Zum Speichern fehlt noch: Betrag")
        case (false, true): return String(localized: "Zum Speichern fehlt noch: Beschreibung")
        case (false, false): return nil
        }
    }
}
