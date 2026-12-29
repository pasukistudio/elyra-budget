import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// The start of the app and the watch both book what is due. The list the
/// interface passes can be older than the store.
@MainActor
struct DoppelbuchungTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        ))
    }

    @Test func aStaleListDoesNotBookAFixedCostTwice() throws {
        let context = try context()
        let area = BudgetGroup.personal()
        context.insert(area)
        let rent = FixedCost(
            title: "Miete", amount: 800, frequency: .monthly, schedule: .firstDayOfMonth,
            anchorDate: date(2026, 12, 1), dayOfMonth: 1, automaticBooking: true, group: area
        )
        context.insert(rent)
        let stale: [ElyraBudget.Transaction] = []

        for _ in 0..<2 {
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: [rent], savingsGoals: [], transactions: stale,
                modelContext: context, through: date(2026, 12, 10), calendar: calendar
            )
        }

        #expect(try context.fetch(FetchDescriptor<ElyraBudget.Transaction>()).count == 1)
    }

    @Test func aStaleListDoesNotBookASavingsRateTwice() throws {
        let context = try context()
        let area = BudgetGroup.personal()
        context.insert(area)
        // No target: nothing but the bookings says that a date is done.
        let reserve = SavingsGoal(
            name: "Rücklage", type: .reserve, targetAmount: nil, contributionAmount: 50,
            frequency: .monthly, schedule: .firstDayOfMonth, anchorDate: date(2026, 12, 1),
            automaticBooking: true, group: area
        )
        context.insert(reserve)
        let stale: [ElyraBudget.Transaction] = []

        for _ in 0..<2 {
            try SavingsGoalScheduler.processAutomaticBookings(
                goals: [reserve], transactions: stale,
                modelContext: context, through: date(2026, 12, 10), calendar: calendar
            )
        }

        #expect(try context.fetch(FetchDescriptor<ElyraBudget.Transaction>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).count == 1)
    }
}
