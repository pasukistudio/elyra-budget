import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// Removing a shared area from this device needs the account. Without
    /// it the work fails; that used to end in the log only, with the area
    /// already hidden. Now the screen is told.
    @Test func failedAreaRemovalIsReportedAndNamesTheArea() async throws {
        let container = try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        try context.save()
        // Der Beobachter bekommt nur die ID: das Modell selbst darf nicht mit.
        let groupID = group.id

        var reported: (UUID?, String?)?
        let observer = NotificationCenter.default.addObserver(
            forName: .elyraAreaRemovalFailed, object: nil, queue: nil
        ) { note in
            // Tests run side by side in one process: only this area counts.
            MainActor.assumeIsolated {
                guard note.object as? UUID == groupID else { return }
                reported = (note.object as? UUID, note.userInfo?["message"] as? String)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        await AreaRemoval.leave.perform(on: group, context: context).value

        #expect(reported?.0 == group.id)
        #expect(reported?.1?.isEmpty == false)
        withExtendedLifetime(container) {}
    }

    @Test func successfulAreaRemovalReportsNothing() async throws {
        let container = try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let group = BudgetGroup(name: "Urlaub")
        context.insert(group)
        try context.save()
        // Der Beobachter bekommt nur die ID: das Modell selbst darf nicht mit.
        let groupID = group.id

        var failed = false
        let observer = NotificationCenter.default.addObserver(
            forName: .elyraAreaRemovalFailed, object: nil, queue: nil
        ) { note in
            // Tests run side by side in one process: only this area counts.
            MainActor.assumeIsolated { if note.object as? UUID == groupID { failed = true } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        await AreaRemoval.archive.perform(on: group, context: context).value

        #expect(!failed)
        #expect(group.isArchived)
        withExtendedLifetime(container) {}
    }
}
