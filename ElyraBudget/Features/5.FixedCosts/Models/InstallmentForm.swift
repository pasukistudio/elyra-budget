import Foundation

/// What a person enters for an installment plan, and what follows from it.
struct InstallmentForm: Equatable {
    enum Mode: String, CaseIterable, Identifiable {
        case rate = "Rate"
        case count = "Anzahl"
        var id: Self { self }

        var title: String {
            switch self {
            case .rate: String(localized: "Rate")
            case .count: String(localized: "Anzahl")
            }
        }
    }

    /// More rates than this is a typing mistake.
    static let maximumRates = 600

    var total: Decimal?
    var mode: Mode = .rate
    var rateInput: Decimal?
    /// Rates in all, the ones paid before included.
    var countInput: Int?
    var paidBeforeCount = 0
    /// For an existing plan: what was stored, kept while the number of rates
    /// paid before stays the same, also when the rate changes.
    var storedPaidBefore: (count: Int, amount: Decimal)?

    /// A typed or pasted rate, to cents: the account keeps no more.
    static func rate(from text: String, decimalSeparator: String) -> Decimal? {
        guard var value = AmountParser.parse(text, typedDecimal: decimalSeparator.first) else { return nil }
        var result = Decimal()
        NSDecimalRound(&result, &value, 2, .plain)
        return result
    }

    var rate: Decimal? {
        switch mode {
        case .rate: return rateInput
        case .count:
            guard let total, let countInput, countInput > 0 else { return nil }
            return InstallmentSchedule.rate(total: total, count: countInput)
        }
    }

    var paidBeforeAmount: Decimal {
        if let storedPaidBefore, storedPaidBefore.count == paidBeforeCount {
            return storedPaidBefore.amount
        }
        return (rate ?? 0) * Decimal(paidBeforeCount)
    }

    /// Why this cannot be saved, or `nil`. Empty fields are not named here.
    var problem: String? {
        guard let total, let rate else { return nil }
        if total <= 0 { return String(localized: "Der Gesamtbetrag muss über null liegen.") }
        if rate <= 0 { return String(localized: "Die Rate muss über null liegen.") }
        if rate > total { return String(localized: "Die Rate ist höher als der Gesamtbetrag.") }
        if paidBeforeAmount >= total { return String(localized: "Damit wäre schon alles bezahlt.") }
        if (total - paidBeforeAmount) / rate > Decimal(Self.maximumRates) {
            return String(localized: "Das wären mehr als \(Self.maximumRates) Raten.")
        }
        return nil
    }

    var isComplete: Bool { total != nil && rate != nil && problem == nil }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.total == rhs.total && lhs.mode == rhs.mode && lhs.rateInput == rhs.rateInput
            && lhs.countInput == rhs.countInput && lhs.paidBeforeCount == rhs.paidBeforeCount
            && lhs.storedPaidBefore?.count == rhs.storedPaidBefore?.count
            && lhs.storedPaidBefore?.amount == rhs.storedPaidBefore?.amount
    }
}
