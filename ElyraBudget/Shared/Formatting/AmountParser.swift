import Foundation

/// Reads amounts typed or exported in German ("1.234,56") or English
/// ("1,234.56") notation.
enum AmountParser {
    /// `typedDecimal` is the decimal separator of the keyboard: alone it
    /// always means decimals, so a typed "33,335" is not read as thousands.
    nonisolated static func parse(_ text: String, typedDecimal: Character? = nil) -> Decimal? {
        var value = text
        for noise in ["€", "$", "£", "EUR", "USD", "GBP", "CHF", " ", "\u{00A0}", "\u{202F}", "'", "’"] {
            value = value.replacingOccurrences(of: noise, with: "")
        }
        value = value.replacingOccurrences(of: "\u{2212}", with: "-")
        // Bank statements often put the minus behind the amount: "12,50-".
        if value.count > 1, value.hasSuffix("-"), !value.hasPrefix("-"), !value.hasPrefix("+") {
            value = "-" + value.dropLast()
        }
        guard !value.isEmpty, value.allSatisfy({ "0123456789.,+-".contains($0) }),
              value.contains(where: \.isNumber),
              // A sign belongs in front, once.
              !value.dropFirst().contains(where: { $0 == "-" || $0 == "+" }) else { return nil }

        let separators = value.filter { $0 == "." || $0 == "," }
        var decimalSeparator: Character?
        if Set(separators).count == 2 {
            // The one further right separates the decimals.
            decimalSeparator = separators.last
        } else if let only = separators.first, separators.count == 1 {
            let parts = value.split(separator: only, omittingEmptySubsequences: false)
            let before = parts[0].filter(\.isNumber)
            // Amounts have at most two decimals, so "1.800" means 1800.
            let groupsThousands = only != typedDecimal
                && parts[1].count == 3 && !before.isEmpty && before != "0"
            decimalSeparator = groupsThousands ? nil : only
        }

        var normalized = ""
        for character in value {
            if character == decimalSeparator {
                normalized.append(".")
            } else if character != "." && character != "," {
                normalized.append(character)
            }
        }
        guard let amount = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              AmountLimit.isWithin(amount) else { return nil }
        return amount
    }
}
