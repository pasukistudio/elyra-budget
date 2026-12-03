import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// Booked transactions keep their `fixedCostID` after the fixed cost is
    /// deleted. Such a backup must still be restorable.
    @Test func backupWithHistoryOfDeletedFixedCostCanBeRestored() throws {
        let schema = Schema([
            UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let booking = Transaction(title: "Miete", amount: 850, group: group)
        let deletedFixedCostID = UUID()
        booking.fixedCostID = deletedFixedCostID
        context.insert(booking)
        try context.save()

        let data = try ElyraBudgetBackupService.exportData(from: context)
        try ElyraBudgetBackupService.importData(data, into: context)

        let restored = try context.fetch(FetchDescriptor<Transaction>())
        #expect(restored.count == 1)
        #expect(restored.first?.fixedCostID == deletedFixedCostID)
    }
}
