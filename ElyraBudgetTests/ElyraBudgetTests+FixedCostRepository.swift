import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func repositoryContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func rentDraft(amount: Decimal, anchorDate: Date) -> FixedCostDraft {
        FixedCostDraft(
            title: "  Miete  ", amount: amount, frequency: .monthly, schedule: .fixedDay,
            anchorDate: anchorDate, automaticBooking: false, reminderEnabled: false,
            isPaused: false, pauseUntil: anchorDate, note: "", budget: nil, group: nil
        )
    }

    @Test func fixedCostRepositoryNormalizesNewEntries() throws {
        let container = try repositoryContainer()
        let repository = SwiftDataFixedCostRepository(modelContext: container.mainContext)
        let anchor = Date(timeIntervalSince1970: 1_700_000_000)

        let saved = try repository.save(rentDraft(amount: -850, anchorDate: anchor), to: nil)

        #expect(saved.title == "Miete")
        #expect(saved.amount == 850)
        #expect(saved.anchorDate == Calendar.autoupdatingCurrent.startOfDay(for: anchor))
        #expect(saved.configurationEffectiveDate == saved.anchorDate)
        #expect(saved.pauseUntil == nil)
        #expect(try repository.allFixedCosts().count == 1)
    }

    @Test func fixedCostRepositoryMovesEffectiveDateOnlyForRealChanges() throws {
        let container = try repositoryContainer()
        let repository = SwiftDataFixedCostRepository(modelContext: container.mainContext)
        let anchor = Date(timeIntervalSince1970: 1_700_000_000)
        let saved = try repository.save(rentDraft(amount: 850, anchorDate: anchor), to: nil)
        let original = saved.configurationEffectiveDate

        try repository.save(rentDraft(amount: 850, anchorDate: anchor), to: saved)
        #expect(saved.configurationEffectiveDate == original)

        // Nothing is booked yet: the open due dates stay due after the change.
        try repository.save(rentDraft(amount: 900, anchorDate: anchor), to: saved)
        #expect(saved.configurationEffectiveDate == original)

        // A new rhythm only applies from today on.
        var quarterly = rentDraft(amount: 900, anchorDate: anchor)
        quarterly.frequency = .quarterly
        try repository.save(quarterly, to: saved)
        #expect(saved.configurationEffectiveDate == Calendar.autoupdatingCurrent.startOfDay(for: .now))
        #expect(try repository.allFixedCosts().count == 1)
    }

    @Test func fixedCostRepositoryDeletes() throws {
        let container = try repositoryContainer()
        let repository = SwiftDataFixedCostRepository(modelContext: container.mainContext)
        let saved = try repository.save(rentDraft(amount: 850, anchorDate: .now), to: nil)

        try repository.delete(saved)

        #expect(try repository.allFixedCosts().isEmpty)
    }
}
