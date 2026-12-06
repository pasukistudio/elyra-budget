import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func backupContainer() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    /// Importing a backup replaces every object, but keeps the IDs. The area
    /// the screen had selected is then an object of the old data. The screen
    /// has to switch to the restored area, or it shows an empty area until
    /// the next launch.
    @Test func selectedAreaFollowsTheRestoredAreaAfterBackupImport() throws {
        let container = try backupContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        context.insert(Transaction(title: "Miete", amount: 850, group: group))
        try context.save()
        let persistedID = group.id.uuidString
        let selectedBefore = group

        let data = try ElyraBudgetBackupService.exportData(from: context)
        try ElyraBudgetBackupService.importData(data, into: context)
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>())

        // The old object is no longer one of the groups on the screen.
        #expect(!groups.contains { $0.persistentModelID == selectedBefore.persistentModelID })

        let chosen = AreaSelection.resolve(
            selected: selectedBefore,
            among: groups,
            persistedID: persistedID
        )
        #expect(chosen?.persistentModelID == groups.first?.persistentModelID)
        #expect(chosen?.transactions?.count == 1)
        withExtendedLifetime(container) {}
    }

    @Test func selectedAreaStaysWhenItIsStillThere() throws {
        let container = try backupContainer()
        let context = container.mainContext
        let first = BudgetGroup(name: "Haushalt")
        let second = BudgetGroup(name: "Urlaub")
        context.insert(first)
        context.insert(second)
        try context.save()

        let chosen = AreaSelection.resolve(
            selected: second,
            among: [first, second],
            persistedID: first.id.uuidString
        )
        #expect(chosen === second)
        withExtendedLifetime(container) {}
    }

    @Test func selectedAreaFallsBackToTheFirstWhenNothingMatches() throws {
        let container = try backupContainer()
        let context = container.mainContext
        let only = BudgetGroup(name: "Haushalt")
        context.insert(only)
        try context.save()

        #expect(AreaSelection.resolve(selected: nil, among: [only], persistedID: "") === only)
        #expect(AreaSelection.resolve(selected: nil, among: [only], persistedID: UUID().uuidString) === only)
        #expect(AreaSelection.resolve(selected: nil, among: [], persistedID: "") == nil)
        withExtendedLifetime(container) {}
    }
}
