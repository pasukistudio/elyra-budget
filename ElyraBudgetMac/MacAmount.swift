import Foundation

/// Beträge in Eingabefeldern, gelesen wie auf iOS.
enum MacAmount {
    /// `nil` = keine gültige Zahl. Versteht auch „1.234,50“.
    static func value(_ text: String) -> Decimal? {
        AmountParser.parse(text, typedDecimal: Locale.current.decimalSeparator?.first)
    }

    static func text(_ amount: Decimal) -> String {
        amount.formatted(.number.grouping(.never).precision(.fractionLength(2)))
    }
}
