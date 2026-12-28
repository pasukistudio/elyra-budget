import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func emptyStore() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    /// A backup made before the receipt was attached, or on a device that had
    /// not fetched it yet, keeps the receipt that is here.
    @Test func restoringABackupWithoutTheReceiptKeepsIt() throws {
        let container = try emptyStore()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let booking = Transaction(title: "Einkauf", amount: 12, group: group)
        context.insert(booking)
        try context.save()
        let data = try ElyraBudgetBackupService.exportData(from: context)

        booking.receiptFilename = "beleg.jpg"
        booking.receiptData = Data([0xFF, 0xD8, 1, 2])
        try context.save()
        try ElyraBudgetBackupService.importData(data, into: context)

        let restored = try #require(try context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(restored.receiptFilename == "beleg.jpg")
        #expect(restored.receiptData == Data([0xFF, 0xD8, 1, 2]))
    }

    /// Something booked on a budget, fixed cost or savings goal that another
    /// device had deleted leaves references to nothing in the backup.
    @Test func backupWithReferencesToDeletedEntriesRestores() throws {
        let container = try emptyStore()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let budget = Budget(name: "Essen", group: group)
        context.insert(budget)
        let goal = SavingsGoal()
        goal.group = group
        context.insert(goal)
        context.insert(SavingsContribution(amount: 5, goal: goal))
        context.insert(Transaction(title: "Einkauf", amount: 12, budget: budget, group: group))
        try context.save()

        let data = try ElyraBudgetBackupService.exportData(from: context)
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        root["budgets"] = [[String: Any]]()
        root["savingsGoals"] = [[String: Any]]()
        try ElyraBudgetBackupService.importData(
            try JSONSerialization.data(withJSONObject: root), into: context
        )

        let restored = try #require(try context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(restored.budget == nil)
        #expect(restored.group != nil)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
    }
}
