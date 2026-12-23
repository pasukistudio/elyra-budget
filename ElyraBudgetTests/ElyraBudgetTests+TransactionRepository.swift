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

    @Test func savingAWithdrawalUnchangedKeepsItInTheGoal() throws {
        let container = try transactionContainer()
        let context = container.mainContext
        let (goal, withdrawal) = try bookedWithdrawal(in: context)

        try SwiftDataTransactionRepository(modelContext: context).update(
            withdrawal,
            with: TransactionDraft(
                title: withdrawal.title, amount: withdrawal.amount, date: withdrawal.date,
                note: "Notiz", type: .refund, budget: nil, group: nil
            ),
            roundUp: noRoundUp(context)
        )

        #expect(goal.savedAmount == 30)
        #expect(withdrawal.savingsContributionID != nil)
    }

    /// A goal with 50 paid in and 20 taken out again.
    private func bookedWithdrawal(in context: ModelContext) throws -> (SavingsGoal, Transaction) {
        _ = try bookedDeposit(in: context)
        let goal = try #require(context.fetch(FetchDescriptor<SavingsGoal>()).first)
        try SwiftDataSavingsRepository(modelContext: context).add(
            SavingsContributionDraft(
                amount: 20, isDeposit: false, date: .now, note: "", budget: nil, group: nil
            ),
            to: goal
        )
        let withdrawal = try #require(
            context.fetch(FetchDescriptor<Transaction>()).first { $0.type == .refund }
        )
        return (goal, withdrawal)
    }

    @Test func changingAWithdrawalMovesAmountAndDateInTheGoal() throws {
        let container = try transactionContainer()
        let context = container.mainContext
        let (goal, withdrawal) = try bookedWithdrawal(in: context)
        let earlier = try #require(Calendar.current.date(byAdding: .day, value: -3, to: withdrawal.date))

        try SwiftDataTransactionRepository(modelContext: context).update(
            withdrawal, with: draft(amount: 35, type: .refund, date: earlier), roundUp: noRoundUp(context)
        )

        let contribution = try #require(
            context.fetch(FetchDescriptor<SavingsContribution>()).first { $0.id == withdrawal.savingsContributionID }
        )
        #expect(contribution.amount == -35)
        #expect(contribution.date == earlier)
        #expect(goal.savedAmount == 15)
    }

    @Test func aWithdrawalCannotBeRaisedAboveWhatTheGoalHolds() throws {
        let container = try transactionContainer()
        let context = container.mainContext
        let (goal, withdrawal) = try bookedWithdrawal(in: context)
        let repository = SwiftDataTransactionRepository(modelContext: context)

        #expect(throws: TransactionRepositoryError.self) {
            try repository.update(
                withdrawal, with: draft(amount: 51, type: .refund), roundUp: noRoundUp(context)
            )
        }
        #expect(withdrawal.amount == 20)
        #expect(goal.savedAmount == 30)

        // Everything that was paid in may go out.
        try repository.update(withdrawal, with: draft(amount: 50, type: .refund), roundUp: noRoundUp(context))
        #expect(goal.savedAmount == 0)
    }

    @Test func convertingAWithdrawalTakesItOutOfTheGoal() throws {
        let container = try transactionContainer()
        let context = container.mainContext
        let (goal, withdrawal) = try bookedWithdrawal(in: context)

        try SwiftDataTransactionRepository(modelContext: context).update(
            withdrawal, with: draft(type: .income), roundUp: noRoundUp(context)
        )

        #expect(withdrawal.savingsContributionID == nil)
        #expect(goal.savedAmount == 50)
    }

    private func noRoundUp(_ context: ModelContext) throws -> RoundUpContext {
        RoundUpContext(
            savingsGoals: try context.fetch(FetchDescriptor<SavingsGoal>()),
            contributions: try context.fetch(FetchDescriptor<SavingsContribution>())
        )
    }

    @Test func movingABookingRoundsItByTheRulesOfTheNewArea() throws {
        let container = try transactionContainer()
        let context = container.mainContext
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let rounding = BudgetGroup(name: "Mit Aufrunden")
        rounding.roundUpTransactionsEnabled = true
        let plain = BudgetGroup(name: "Ohne")
        context.insert(rounding)
        context.insert(plain)

        var first = draft(amount: Decimal(string: "4.30")!)
        first.group = rounding
        first.receiptFilename = "beleg.jpg"
        first.receiptData = Data([1, 2, 3])
        try repository.create(first, roundUp: noRoundUp(context))
        let before = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(before.amount == 5)
        let oldID = before.id

        var moved = first
        moved.group = plain
        moved.amount = before.amount
        try repository.update(before, with: moved, roundUp: noRoundUp(context))

        let all = try context.fetch(FetchDescriptor<Transaction>())
        let after = try #require(all.first)
        #expect(all.count == 1)
        #expect(after.id != oldID)
        #expect(after.group === plain)
        #expect(after.amount == Decimal(string: "4.30"))
        #expect(after.roundUpSavingsContributionID == nil)
        #expect(after.receiptFilename == "beleg.jpg")
        #expect(after.receiptData == Data([1, 2, 3]))
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
    }

    @Test func bookingFromASavingsGoalCannotChangeItsArea() throws {
        let container = try transactionContainer()
        let context = container.mainContext
        let transaction = try bookedDeposit(in: context)
        let old = BudgetGroup(name: "Alt")
        let new = BudgetGroup(name: "Neu")
        context.insert(old)
        context.insert(new)
        transaction.group = old
        try context.save()
        #expect(!SwiftDataTransactionRepository.canChangeArea(transaction))

        var moved = draft(amount: 50)
        moved.group = new
        #expect(throws: TransactionRepositoryError.self) {
            try SwiftDataTransactionRepository(modelContext: context)
                .update(transaction, with: moved, roundUp: self.noRoundUp(context))
        }
        #expect(transaction.group === old)
    }

    @Test func missingInputNamesWhatKeepsSavingDisabled() {
        #expect(MissingInput.hint(title: "", amount: 0) == "Zum Speichern fehlt noch: Betrag und Beschreibung")
        #expect(MissingInput.hint(title: "Kino", amount: 0) == "Zum Speichern fehlt noch: Betrag")
        #expect(MissingInput.hint(title: "", amount: 5) == "Zum Speichern fehlt noch: Beschreibung")
        #expect(MissingInput.hint(title: "Kino", amount: 5) == nil)
    }

    @Test func missingInputCallsTheFieldALabelForFixedCosts() {
        #expect(MissingInput.hint(title: "", amount: 0, field: .label) == "Zum Speichern fehlt noch: Betrag und Bezeichnung")
        #expect(MissingInput.hint(title: "", amount: 5, field: .label) == "Zum Speichern fehlt noch: Bezeichnung")
        #expect(MissingInput.hint(title: "Miete", amount: 0, field: .label) == "Zum Speichern fehlt noch: Betrag")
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
