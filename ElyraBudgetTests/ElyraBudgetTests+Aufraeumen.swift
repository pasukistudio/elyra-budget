import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private var cleanupCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// The marker format feeds booking IDs, so it must stay exactly as it was.
    @Test func occurrenceMarkerKeepsItsFormatForBothSchedulers() {
        let id = UUID()
        let date = cleanupCalendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        let expected = "\(id.uuidString)-2026-3-7"

        #expect(OccurrenceDay.marker(id: id, date: date, calendar: cleanupCalendar) == expected)
        #expect(FixedCostScheduler.marker(for: id, date: date, calendar: cleanupCalendar) == expected)
        #expect(SavingsGoalScheduler.marker(for: id, date: date, calendar: cleanupCalendar) == expected)
    }

    @Test func effectiveBudgetImpactFollowsTheBudgetsRule() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let budget = Budget(name: "Wohnen", limit: 500)
        budget.includesFixedCosts = false
        let fixed = Transaction(amount: 100, date: .now, budget: budget)
        fixed.fixedCostID = UUID()
        let plain = Transaction(amount: 40, date: .now, budget: budget)
        let loose = Transaction(amount: 25, date: .now)
        container.mainContext.insert(budget)
        container.mainContext.insert(fixed)
        container.mainContext.insert(plain)
        container.mainContext.insert(loose)

        #expect(fixed.effectiveBudgetImpact == 0)
        #expect(plain.effectiveBudgetImpact == 40)
        #expect(loose.effectiveBudgetImpact == loose.budgetImpact)
    }
}
