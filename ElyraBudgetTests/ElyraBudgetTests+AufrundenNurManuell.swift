import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func manualRoundUpContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    /// Only an expense entered by hand is rounded. A booking of a fixed cost
    /// is left alone, also when it is edited, and a repair run skips it.
    @Test func aFixedCostBookingIsNeverRoundedOrRepaired() throws {
        let container = try manualRoundUpContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Bereich")
        group.roundUpTransactionsEnabled = true
        context.insert(group)
        let booking = Transaction(title: "Miete", amount: Decimal(string: "12.30")!, type: .expense, group: group)
        booking.fixedCostID = UUID()
        booking.fixedCostOccurrenceDate = booking.date
        context.insert(booking)

        try TransactionRoundUpService.applyIfNeeded(
            to: booking, group: group, savingsGoals: [], contributions: [], modelContext: context
        )
        try TransactionRoundUpService.applyAllIfNeeded(
            transactions: [booking], groups: [group], savingsGoals: [], contributions: [], modelContext: context
        )

        #expect(booking.amount == Decimal(string: "12.30"))
        #expect(booking.roundUpOriginalAmount == nil)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
    }

    @Test func anAlreadyRoundedFixedCostBookingStaysAsItIs() throws {
        let container = try manualRoundUpContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Bereich")
        group.roundUpTransactionsEnabled = true
        context.insert(group)
        let reserve = SavingsGoal(name: TransactionRoundUpService.reserveName, type: .reserve, group: group)
        context.insert(reserve)
        group.roundUpReserveID = reserve.id
        let booking = Transaction(title: "Miete", amount: 13, type: .expense, group: group)
        booking.fixedCostID = UUID()
        booking.fixedCostOccurrenceDate = booking.date
        booking.roundUpOriginalAmount = Decimal(string: "12.3")
        let contribution = SavingsContribution(amount: Decimal(string: "0.7")!, date: booking.date, goal: reserve)
        contribution.transactionID = booking.id
        booking.roundUpSavingsContributionID = contribution.id
        context.insert(booking)
        context.insert(contribution)

        try TransactionRoundUpService.applyAllIfNeeded(
            transactions: [booking], groups: [group], savingsGoals: [reserve],
            contributions: [contribution], modelContext: context
        )

        #expect(booking.amount == 13)
        #expect(booking.roundUpOriginalAmount == Decimal(string: "12.3"))
        #expect(booking.roundUpSavingsContributionID == contribution.id)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).count == 1)
    }

    @Test func importedExpensesAreNotRounded() throws {
        let container = try manualRoundUpContainer()
        let context = container.mainContext
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let group = BudgetGroup(name: "Bereich")
        group.roundUpTransactionsEnabled = true
        context.insert(group)
        let draft = TransactionDraft(
            title: "Import", amount: Decimal(string: "4.30")!, date: .now, note: "",
            type: .expense, budget: nil, group: group
        )

        try repository.importTransactions(
            [draft], roundUp: RoundUpContext(savingsGoals: [], contributions: [])
        )

        let saved = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(saved.amount == Decimal(string: "4.30"))
        #expect(saved.roundUpOriginalAmount == nil)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
    }

    /// Editing the amount of an excluded booking that was rounded earlier: the
    /// new amount stays as typed and the old difference leaves the reserve.
    @Test func editingTheAmountOfARoundedFixedCostBookingKeepsTheTypedAmount() throws {
        let container = try manualRoundUpContainer()
        let context = container.mainContext
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let group = BudgetGroup(name: "Bereich")
        group.roundUpTransactionsEnabled = true
        context.insert(group)
        let reserve = SavingsGoal(name: TransactionRoundUpService.reserveName, type: .reserve, group: group)
        context.insert(reserve)
        group.roundUpReserveID = reserve.id
        let booking = Transaction(title: "Miete", amount: 13, type: .expense, group: group)
        booking.fixedCostID = UUID()
        booking.fixedCostOccurrenceDate = booking.date
        booking.roundUpOriginalAmount = Decimal(string: "12.3")
        let contribution = SavingsContribution(amount: Decimal(string: "0.7")!, date: booking.date, goal: reserve)
        contribution.transactionID = booking.id
        booking.roundUpSavingsContributionID = contribution.id
        context.insert(booking)
        context.insert(contribution)
        let draft = TransactionDraft(
            title: "Miete", amount: Decimal(string: "14.20")!, date: booking.date, note: "",
            type: .expense, budget: nil, group: group
        )

        try repository.update(
            booking, with: draft, roundUp: RoundUpContext(savingsGoals: [reserve], contributions: [contribution])
        )

        #expect(booking.amount == Decimal(string: "14.20"))
        #expect(booking.roundUpOriginalAmount == nil)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
    }
}

@MainActor
extension ElyraBudgetTests {
    /// A reserve made in the other language is still the reserve, and its
    /// contribution keeps the note it has.
    @Test(arguments: ["Aufrundungs-Rücklage", "Round-Up Reserve"])
    func aReserveOfEitherLanguageIsFoundAgain(name: String) throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let group = BudgetGroup(name: "Bereich")
        group.roundUpTransactionsEnabled = true
        context.insert(group)
        let reserve = SavingsGoal(name: name, type: .reserve, group: group)
        context.insert(reserve)
        let booking = Transaction(title: "Brot", amount: Decimal(string: "2.3")!, type: .expense, group: group)
        context.insert(booking)

        try TransactionRoundUpService.applyIfNeeded(
            to: booking, group: group, savingsGoals: [reserve], contributions: [], modelContext: context
        )

        #expect(group.roundUpReserveID == reserve.id)
        #expect(try context.fetch(FetchDescriptor<SavingsGoal>()).count == 1)
        let contribution = try #require(context.fetch(FetchDescriptor<SavingsContribution>()).first)
        let other = "Round-up for Brot"
        contribution.note = other
        try TransactionRoundUpService.applyIfNeeded(
            to: booking, group: group, savingsGoals: [reserve], contributions: [contribution], modelContext: context
        )
        #expect(contribution.note == other)
    }
}
