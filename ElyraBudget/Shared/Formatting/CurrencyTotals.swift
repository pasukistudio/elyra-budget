import Foundation

/// Totals over bookings of several areas. Amounts in different currencies are
/// never added up and never converted: each currency gets its own total.
enum CurrencyTotals {
    /// The currency of a booking is the one of its area; without an area the
    /// fallback applies.
    static func code(of transaction: Transaction, fallback: String) -> String {
        transaction.effectiveGroup?.currencyRawValue ?? fallback
    }

    /// The codes in the order the app lists its currencies, a code this version
    /// does not know after them, alphabetically.
    static func ordered(_ codes: some Sequence<String>) -> [String] {
        let known = AppCurrency.allCases.map(\.rawValue)
        return Set(codes).sorted { lhs, rhs in
            let left = known.firstIndex(of: lhs) ?? known.count
            let right = known.firstIndex(of: rhs) ?? known.count
            return left == right ? lhs < rhs : left < right
        }
    }

    /// The bookings split by currency, in the order of `ordered`.
    static func grouped(
        _ transactions: [Transaction],
        fallback: String
    ) -> [(code: String, transactions: [Transaction])] {
        let byCode = Dictionary(grouping: transactions) { code(of: $0, fallback: fallback) }
        return ordered(byCode.keys).map { ($0, byCode[$0] ?? []) }
    }

    /// One total per currency, side by side: "€1,200.00 · £310.00". With a
    /// single currency it is the plain formatted amount. Without bookings the
    /// total of the fallback currency, zero.
    static func text(
        of transactions: [Transaction],
        fallback: String,
        locale: Locale = .autoupdatingCurrent,
        amount: ([Transaction]) -> Decimal
    ) -> String {
        let groups = grouped(transactions, fallback: fallback)
        guard !groups.isEmpty else {
            return Decimal.zero.formatted(.currency(code: fallback).locale(locale))
        }
        return groups
            .map { amount($0.transactions).formatted(.currency(code: $0.code).locale(locale)) }
            .joined(separator: " · ")
    }
}
