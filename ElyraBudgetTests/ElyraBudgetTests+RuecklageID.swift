import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func roundUpContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    /// Rounds up one booking with the given ID in a fresh store, like one device.
    private func roundedContributionID(for transactionID: UUID) throws -> UUID? {
        let container = try roundUpContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Bereich")
        group.roundUpTransactionsEnabled = true
        context.insert(group)
        let transaction = Transaction(title: "Abo", amount: Decimal(string: "4.30")!, type: .expense, group: group)
        transaction.id = transactionID
        context.insert(transaction)
        try TransactionRoundUpService.applyIfNeeded(
            to: transaction, group: group, savingsGoals: [], contributions: [], modelContext: context
        )
        let contributions = try context.fetch(FetchDescriptor<SavingsContribution>())
        #expect(contributions.count == 1)
        return transaction.roundUpSavingsContributionID
    }

    @Test func twoDevicesRoundingTheSameBookingMakeTheSameContribution() throws {
        let id = UUID()

        let first = try roundedContributionID(for: id)
        let second = try roundedContributionID(for: id)

        #expect(first != nil)
        #expect(first == second)
    }

    @Test func aContributionOfAnotherDeviceIsReusedNotDuplicated() throws {
        let container = try roundUpContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Bereich")
        group.roundUpTransactionsEnabled = true
        context.insert(group)
        let transaction = Transaction(title: "Abo", amount: Decimal(string: "4.30")!, type: .expense, group: group)
        context.insert(transaction)
        // The other device's contribution came in with the sync; the booking
        // here does not know it yet.
        let reserve = SavingsGoal(name: TransactionRoundUpService.reserveName, type: .reserve, group: group)
        context.insert(reserve)
        group.roundUpReserveID = reserve.id
        let remote = SavingsContribution(amount: Decimal(string: "0.7")!, date: transaction.date, goal: reserve)
        remote.id = TransactionRoundUpService.contributionID(for: transaction)
        context.insert(remote)

        try TransactionRoundUpService.applyIfNeeded(
            to: transaction, group: group, savingsGoals: [reserve], contributions: [remote], modelContext: context
        )

        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).count == 1)
        #expect(transaction.roundUpSavingsContributionID == remote.id)
        #expect(transaction.amount == 5)
    }
}
