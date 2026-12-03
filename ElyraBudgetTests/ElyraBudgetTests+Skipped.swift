import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func skippedContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    @Test func deletedAutomaticSavingsBookingStaysDeleted() throws {
        let container = try skippedContainer()
        let context = container.mainContext
        let goal = SavingsGoal(name: "Urlaub", contributionAmount: 50, anchorDate: .now, automaticBooking: true)
        context.insert(goal)
        func book() throws {
            try SavingsGoalScheduler.processAutomaticBookings(
                goals: [goal],
                transactions: context.fetch(FetchDescriptor<Transaction>()),
                modelContext: context
            )
        }
        try book()
        let booking = try #require(context.fetch(FetchDescriptor<Transaction>()).first)

        try SwiftDataTransactionRepository(modelContext: context).delete(booking)
        try book()

        #expect(try context.fetch(FetchDescriptor<Transaction>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
        #expect(!goal.skippedOccurrences.isEmpty)
    }

    @Test func deletedAutomaticFixedCostBookingStaysDeletedButManualOnesReturn() throws {
        let container = try skippedContainer()
        let context = container.mainContext
        let today = Calendar.autoupdatingCurrent.component(.day, from: .now)
        let automatic = FixedCost(
            title: "Miete", amount: 850, anchorDate: .now, dayOfMonth: today, automaticBooking: true
        )
        let manual = FixedCost(
            title: "Strom", amount: 60, anchorDate: .now, dayOfMonth: today, automaticBooking: false
        )
        context.insert(automatic)
        context.insert(manual)
        func transactions() throws -> [Transaction] { try context.fetch(FetchDescriptor<Transaction>()) }
        func book() throws {
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: [automatic, manual], savingsGoals: [],
                transactions: transactions(), modelContext: context
            )
        }
        try book()
        let due = try #require(FixedCostScheduler.pendingManualBookings(
            fixedCosts: [manual], transactions: transactions()
        ).first)
        try FixedCostScheduler.book(
            fixedCost: manual, dueDate: due.dueDate, savingsGoals: [], modelContext: context
        )

        #expect(try transactions().count == 2)

        let repository = SwiftDataTransactionRepository(modelContext: context)
        for transaction in try transactions() {
            try repository.delete(transaction)
        }
        try book()

        #expect(try transactions().isEmpty)
        #expect(manual.skippedOccurrences.isEmpty)
        // A deleted automatic booking is not shown as planned or due either.
        #expect(automatic.occurrenceDates(through: .now).isEmpty)
        #expect(try FixedCostScheduler.pendingManualBookings(
            fixedCosts: [automatic, manual], transactions: transactions()
        ).map(\.fixedCost.title) == ["Strom"])
    }

    @Test func skippedOccurrencesSurviveBackup() throws {
        let container = try skippedContainer()
        let context = container.mainContext
        let goal = SavingsGoal(name: "Urlaub")
        goal.skippedOccurrences = "2026-11-18"
        context.insert(goal)
        try context.save()

        let data = try ElyraBudgetBackupService.exportData(from: context)
        try ElyraBudgetBackupService.importData(data, into: context)

        #expect(try context.fetch(FetchDescriptor<SavingsGoal>()).first?.skippedOccurrences == "2026-11-18")
    }
}
