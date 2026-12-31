import Foundation

/// Why a month shows no budgets: there are none at all, or there are some and
/// they do not count there. A new budget counts from the month it was made in,
/// so an earlier month looks empty right after creating one.
enum BudgetMonthHint: Equatable {
    case noBudgets
    /// Every budget began later than the month shown.
    case startsLater(Date)
    case noneThisMonth

    /// `budgets` are those of the chosen area.
    static func of(_ budgets: [Budget], in month: Date, calendar: Calendar = .autoupdatingCurrent) -> Self {
        let active = budgets.filter { !$0.isHidden && !$0.isArchived }
        guard !active.isEmpty else { return .noBudgets }
        let first = active.map { BudgetLimits.entries(in: $0.limitHistory).first?.from ?? 0 }.min() ?? 0
        guard BudgetLimits.monthNumber(month, calendar) < first,
              let start = OccurrenceDay.gregorian(calendar).date(
                  from: DateComponents(year: first / 12, month: first % 12 + 1, day: 1)
              ) else { return .noneThisMonth }
        return .startsLater(start)
    }

    static func isPast(_ month: Date, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        BudgetLimits.monthNumber(month, calendar) < BudgetLimits.monthNumber(now, calendar)
    }

    static func monthName(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year())
    }
}
