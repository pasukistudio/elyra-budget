import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func savingsContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func vacationDraft(type: SavingsGoalType = .goal) -> SavingsGoalDraft {
        SavingsGoalDraft(
            name: " Urlaub ", type: type, iconName: "airplane", iconColorHex: "#007AFF",
            targetAmount: -1_200, targetDate: nil, contributionAmount: -75,
            frequency: .monthly, schedule: .fixedDay, anchorDate: .now,
            automaticBooking: false, note: "", budget: nil, fixedCost: nil, group: nil
        )
    }

    @Test func savingsRepositoryNormalizesGoalsAndReserves() throws {
        let container = try savingsContainer()
        let repository = SwiftDataSavingsRepository(modelContext: container.mainContext)

        let goal = try repository.save(vacationDraft(), to: nil)
        #expect(goal.name == "Urlaub")
        #expect(goal.targetAmount == 1_200)
        #expect(goal.contributionAmount == 75)

        try repository.save(vacationDraft(type: .reserve), to: goal)
        #expect(goal.targetAmount == nil)
        #expect(try container.mainContext.fetch(FetchDescriptor<SavingsGoal>()).count == 1)
    }

    @Test func savingsRepositoryBooksContributionWithLinkedTransaction() throws {
        let container = try savingsContainer()
        let context = container.mainContext
        let repository = SwiftDataSavingsRepository(modelContext: context)
        let goal = try repository.save(vacationDraft(), to: nil)

        try repository.add(
            SavingsContributionDraft(
                amount: 50, isDeposit: false, date: .now, note: "", budget: nil, group: nil
            ),
            to: goal
        )

        let contribution = try #require(context.fetch(FetchDescriptor<SavingsContribution>()).first)
        let transaction = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(contribution.amount == -50)
        #expect(transaction.type == .refund)
        #expect(transaction.savingsContributionID == contribution.id)
        #expect(contribution.transactionID == transaction.id)
    }

    @Test func savingsRepositoryDeleteKeepsTransactions() throws {
        let container = try savingsContainer()
        let context = container.mainContext
        let repository = SwiftDataSavingsRepository(modelContext: context)
        let goal = try repository.save(vacationDraft(), to: nil)
        try repository.add(
            SavingsContributionDraft(
                amount: 50, isDeposit: true, date: .now, note: "", budget: nil, group: nil
            ),
            to: goal
        )

        try repository.delete(goal)

        #expect(try context.fetch(FetchDescriptor<SavingsGoal>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
        let transaction = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(transaction.savingsGoalID == nil)
        #expect(transaction.savingsContributionID == nil)
    }
}
