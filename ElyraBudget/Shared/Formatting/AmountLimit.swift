import SwiftUI

/// The largest amount the account can keep: the server stores amounts as
/// numeric(14,2). A larger one would be refused at the sync.
enum AmountLimit {
    nonisolated static let maxIntegerDigits = 12
    nonisolated static let maximum = Decimal(string: "999999999999.99", locale: Locale(identifier: "en_US_POSIX"))!

    nonisolated static func isWithin(_ value: Decimal) -> Bool {
        value >= -maximum && value <= maximum
    }

    nonisolated static func clamped(_ value: Decimal) -> Decimal {
        min(max(value, -maximum), maximum)
    }
}

extension View {
    /// A typed amount never goes beyond what the account can keep.
    func amountLimit(_ amount: Binding<Decimal?>) -> some View {
        onChange(of: amount.wrappedValue) { _, value in
            if let value, !AmountLimit.isWithin(value) { amount.wrappedValue = AmountLimit.clamped(value) }
        }
    }

    func amountLimit(_ amount: Binding<Decimal>) -> some View {
        onChange(of: amount.wrappedValue) { _, value in
            if !AmountLimit.isWithin(value) { amount.wrappedValue = AmountLimit.clamped(value) }
        }
    }
}
