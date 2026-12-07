import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func fixedCostsKeepTheirOrderAfterBackupImport() throws {
        let container = try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        for title in ["Strom", "Miete", "Ärztekasse", "Internet", "Miete"] {
            context.insert(FixedCost(title: title, amount: 10, group: group))
        }
        try context.save()
        let before = FixedCost.inDisplayOrder(try context.fetch(FetchDescriptor<FixedCost>()))
        let idsBefore = before.map(\.id)
        #expect(before.map(\.title) == ["Ärztekasse", "Internet", "Miete", "Miete", "Strom"])

        let data = try ElyraBudgetBackupService.exportData(from: context)
        try ElyraBudgetBackupService.importData(data, into: context)

        let after = FixedCost.inDisplayOrder(try context.fetch(FetchDescriptor<FixedCost>()))
        #expect(after.map(\.id) == idsBefore)
        withExtendedLifetime(container) {}
    }
}
