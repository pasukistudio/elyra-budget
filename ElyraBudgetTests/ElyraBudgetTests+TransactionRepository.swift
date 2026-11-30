import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func transactionContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func draft(
        amount: Decimal = 20,
        type: TransactionType = .expense,
        date: Date = .now
    ) -> TransactionDraft {
        TransactionDraft(
            title: "Einkauf", amount: amount, date: date, note: "",
            type: type, budget: nil, group: nil
        )
    }

    /// A deposit of 50 with its linked expense, as the savings screen books it.
    private func bookedDeposit(in context: ModelContext) throws -> Transaction {
        let goal = SavingsGoal(name: "Urlaub")
        context.insert(goal)
        try SwiftDataSavingsRepository(modelContext: context).add(
            SavingsContributionDraft(
                amount: 50, isDeposit: true, date: .now, note: "", budget: nil, group: nil
            ),
            to: goal
        )
        return try #require(context.fetch(FetchDescriptor<Transaction>()).first)
    }

    private func noRoundUp(_ context: ModelContext) throws -> RoundUpContext {
        RoundUpContext(
            savingsGoals: try context.fetch(FetchDescriptor<SavingsGoal>()),
            contributions: try context.fetch(FetchDescriptor<SavingsContribution>())
        )
    }

    @Test func transactionRepositoryKeepsLinkedContributionInStep() throws {
        let container = try transactionContainer()
        let context = container.mainContext
        let transaction = try bookedDeposit(in: context)
        let repository = SwiftDataTransactionRepository(modelContext: context)

        try repository.update(transaction, with: draft(amount: 70), roundUp: noRoundUp(context))

        let contribution = try #require(context.fetch(FetchDescriptor<SavingsContribution>()).first)
        #expect(contribution.amount == 70)
    }

    @Test func transactionRepositoryRemovesContributionWhenTypeChanges() throws {
        let container = try transactionContainer()
        let context = container.mainContext
        let transaction = try bookedDeposit(in: context)
        let repository = SwiftDataTransactionRepository(modelContext: context)

        try repository.update(transaction, with: draft(type: .income), roundUp: noRoundUp(context))

        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
        #expect(transaction.savingsContributionID == nil)
        #expect(transaction.savingsGoalID == nil)
    }

    @Test func transactionRepositoryDeleteRemovesLinkedContribution() throws {
        let container = try transactionContainer()
        let context = container.mainContext
        let transaction = try bookedDeposit(in: context)

        try SwiftDataTransactionRepository(modelContext: context).delete(transaction)

        #expect(try context.fetch(FetchDescriptor<Transaction>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
    }

    @Test func transactionRepositoryImportsAllRows() throws {
        let container = try transactionContainer()
        let context = container.mainContext

        try SwiftDataTransactionRepository(modelContext: context).importTransactions(
            [draft(), draft(amount: 5)],
            roundUp: noRoundUp(context)
        )

        #expect(try context.fetch(FetchDescriptor<Transaction>()).count == 2)
    }
}
