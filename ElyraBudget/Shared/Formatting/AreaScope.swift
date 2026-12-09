import Foundation

/// Which areas a screen adds up. The screens show one area at a time; without
/// a selected area they would add up all of them. Areas with different
/// currencies must never end up in one total, so then only the areas in the
/// currency being shown are taken.
enum AreaScope {
    static func contains(_ group: BudgetGroup?, selected: BudgetGroup?, currencyCode: String) -> Bool {
        if let selected { return group === selected }
        guard let group else { return true }
        return group.currencyRawValue == currencyCode
    }
}
