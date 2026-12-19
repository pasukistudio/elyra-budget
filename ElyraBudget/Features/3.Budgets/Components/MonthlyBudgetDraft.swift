import Foundation

/// The two amounts the monthly budget editor shows for one area, as the
/// person has them in the fields.
struct MonthlyBudgetDraft: Equatable {
    /// The budget for every month without a value of its own. Empty means no limit.
    var standard: Decimal?
    /// The value of the shown month. Empty means the month follows the standard.
    var monthValue: Decimal?
    private let openedWithStandard: Decimal?
    private let openedWithMonthValue: Decimal?

    init(group: BudgetGroup, month: Date) {
        standard = group.standardMonthlyBudget > 0 ? group.standardMonthlyBudget : nil
        monthValue = group.monthlyAllocation(for: month)?.amount
        openedWithStandard = standard
        openedWithMonthValue = monthValue
    }

    /// What was not touched is left as the area holds it now: a month value
    /// stays even if it equals the standard (it was set on purpose), and a
    /// standard changed elsewhere meanwhile is not written back.
    var change: MonthlyBudgetChange {
        MonthlyBudgetChange(
            standard: standard == openedWithStandard ? nil : max(.zero, standard ?? .zero),
            monthValue: monthValue,
            keepsMonthValue: monthValue == openedWithMonthValue
        )
    }

    /// The fields for the unsaved-changes check. A typed zero for the month
    /// is not the same as an empty field.
    var editorFields: [(any Hashable)?] {
        [standard, monthValue.map { "value \($0)" } ?? "standard"]
    }
}
