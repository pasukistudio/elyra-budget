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

    // MARK: - Removed field "appLockEnabled"

    private func backupJSON(profileExtra: String) throws -> Data {
        let container = try freshContainer()
        let context = container.mainContext
        context.insert(UserSettings(name: "Alex"))
        let data = try ElyraBudgetBackupService.exportData(from: context)
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var profiles = try #require(root["profiles"] as? [[String: Any]])
        profiles[0].removeValue(forKey: "appLockEnabled")
        if profileExtra == "true" { profiles[0]["appLockEnabled"] = true }
        if profileExtra == "false" { profiles[0]["appLockEnabled"] = false }
        root["profiles"] = profiles
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func freshContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return container
    }

    /// Backups from versions that still wrote the field must import.
    @Test func backupWithOldAppLockFieldStillImports() throws {
        let container = try freshContainer()
        let context = container.mainContext
        try ElyraBudgetBackupService.importData(try backupJSON(profileExtra: "true"), into: context)
        #expect(try context.fetch(FetchDescriptor<UserSettings>()).first?.name == "Alex")
    }

    /// New backups do not need the field to be read.
    @Test func backupWithoutAppLockFieldImports() throws {
        let container = try freshContainer()
        let context = container.mainContext
        try ElyraBudgetBackupService.importData(try backupJSON(profileExtra: "none"), into: context)
        #expect(try context.fetch(FetchDescriptor<UserSettings>()).first?.name == "Alex")
    }

    /// Version 1.6.0 reads the field as a required Bool. New exports keep
    /// writing it (always false) so that those versions can still read them.
    @Test func exportKeepsWritingAppLockFieldForOlderVersions() throws {
        let container = try freshContainer()
        let context = container.mainContext
        context.insert(UserSettings(name: "Alex"))
        let data = try ElyraBudgetBackupService.exportData(from: context)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let profile = try #require((root["profiles"] as? [[String: Any]])?.first)
        #expect(profile["appLockEnabled"] as? Bool == false)
    }
}
