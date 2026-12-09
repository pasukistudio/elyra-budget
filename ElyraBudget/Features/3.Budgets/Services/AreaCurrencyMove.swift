import Foundation

/// A booking, savings goal or fixed cost keeps the currency of its area. It
/// can only go to an area with the same currency; nothing is converted.
enum AreaMoveError: LocalizedError {
    case differentCurrency

    var errorDescription: String? {
        String(localized: "Der andere Bereich hat eine andere Währung. Beträge werden nie umgerechnet, deshalb lässt sich hier nichts dorthin verschieben.")
    }
}

extension BudgetGroup {
    /// Whether something may move from one area to the other. No area on either
    /// side has nothing to compare.
    static func canMove(from old: BudgetGroup?, to new: BudgetGroup?) -> Bool {
        guard let old, let new, old !== new else { return true }
        return old.currencyRawValue == new.currencyRawValue
    }

    static func requireSameCurrency(from old: BudgetGroup?, to new: BudgetGroup?) throws {
        guard canMove(from: old, to: new) else { throw AreaMoveError.differentCurrency }
    }
}
