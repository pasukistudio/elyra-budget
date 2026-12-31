import Foundation
import Testing
@testable import ElyraBudget

@MainActor
struct BudgetLeerzustandTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    private func date(_ year: Int, _ month: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: 10))!
    }

    private func budget(since year: Int, _ month: Int) -> Budget {
        let budget = Budget(name: "Essen", limit: 300)
        budget.limitHistory = "\(year * 12 + month - 1):300"
        return budget
    }

    @Test func anEarlierMonthSaysWhenTheBudgetsStart() {
        let budgets = [budget(since: 2026, 12), budget(since: 2027, 2)]
        let first = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!

        #expect(BudgetMonthHint.of(budgets, in: date(2026, 11), calendar: calendar) == .startsLater(first))
        #expect(BudgetMonthHint.of(budgets, in: date(2026, 12), calendar: calendar) == .noneThisMonth)
    }

    @Test func withoutBudgetsThereIsNothingToStart() {
        let gone = budget(since: 2026, 12)
        gone.isArchived = true

        #expect(BudgetMonthHint.of([], in: date(2026, 11), calendar: calendar) == .noBudgets)
        #expect(BudgetMonthHint.of([gone], in: date(2026, 11), calendar: calendar) == .noBudgets)
    }

    @Test func aBudgetFromBeforeTheHistoryCountsFromTheBeginning() {
        let old = Budget(name: "Essen", limit: 300)

        #expect(BudgetMonthHint.of([old], in: date(2020, 1), calendar: calendar) == .noneThisMonth)
    }

    @Test func onlyEarlierMonthsArePast() {
        let now = date(2026, 12)

        #expect(BudgetMonthHint.isPast(date(2026, 11), now: now, calendar: calendar))
        #expect(!BudgetMonthHint.isPast(date(2026, 12), now: now, calendar: calendar))
        #expect(!BudgetMonthHint.isPast(date(2027, 1), now: now, calendar: calendar))
    }
}
