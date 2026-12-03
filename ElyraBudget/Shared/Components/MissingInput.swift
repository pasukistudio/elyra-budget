import Foundation

/// Says why "Speichern" is still grey.
enum MissingInput {
    static func hint(title: String, amount: Decimal) -> String? {
        var missing: [String] = []
        if amount <= 0 { missing.append("Betrag") }
        if title.isEmpty { missing.append("Beschreibung") }
        guard !missing.isEmpty else { return nil }
        return "Zum Speichern fehlt noch: " + missing.joined(separator: " und ")
    }
}
