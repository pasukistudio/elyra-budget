import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// A booking that is no longer a rounded expense loses the original amount
    /// of the round-up together with its reserve contribution.
    @Test func repairDropsTheOriginalAmountOfABookingThatIsNoLongerAnExpense() throws {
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
        // As it arrives from a device that changed the type without the
        // original amount: an income that still carries the old note.
        let income = Transaction(title: "Gehalt", amount: 5, type: .income, group: group)
        income.roundUpOriginalAmount = Decimal(string: "4.3")
        context.insert(income)

        try TransactionRoundUpService.applyAllIfNeeded(
            transactions: [income], groups: [group], savingsGoals: [], contributions: [], modelContext: context
        )

        #expect(income.roundUpOriginalAmount == nil)
        #expect(income.amount == 5)
        #expect(!TransactionRoundUpService.wasRoundedUp(income))
    }
}
