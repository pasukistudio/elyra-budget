import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
struct PauseHinweisTests {
    /// What the hint in the editor says: dates from before and during a pause
    /// that were not booked do not come back, with or without an end.
    @Test(arguments: [false, true])
    func resumingDoesNotCatchUp(hasEnd: Bool) throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let calendar = Calendar.autoupdatingCurrent
        let today = calendar.startOfDay(for: .now)
        let start = try #require(calendar.date(byAdding: .month, value: -3, to: today))
        let cost = FixedCost(title: "Miete", amount: 10, anchorDate: start, dayOfMonth: 1, automaticBooking: false)
        cost.schedule = .firstDayOfMonth
        container.mainContext.insert(cost)
        #expect(try #require(cost.nextOpenDueDate(transactions: [])) < today)

        let repository = SwiftDataFixedCostRepository(modelContext: container.mainContext)
        func draft(paused: Bool) throws -> FixedCostDraft {
            FixedCostDraft(
                title: cost.title, amount: cost.amount, frequency: cost.frequency, schedule: cost.schedule,
                anchorDate: cost.anchorDate, automaticBooking: false, reminderEnabled: true,
                isPaused: paused, pauseUntil: try #require(calendar.date(byAdding: .month, value: hasEnd ? 1 : 0, to: today)),
                note: "", budget: nil, group: nil, installment: nil
            )
        }
        try repository.save(try draft(paused: true), to: cost)
        // A pause without an end can only come from a sync or a backup.
        if !hasEnd { cost.pauseUntil = nil }
        try repository.save(try draft(paused: false), to: cost)

        #expect(try #require(cost.nextOpenDueDate(transactions: [])) >= today)
    }
}
