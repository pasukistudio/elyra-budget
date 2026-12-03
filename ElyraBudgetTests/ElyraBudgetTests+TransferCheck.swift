import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
@MainActor
extension ElyraBudgetTests {
    @Test func transferCheckCountsAreasAndNamesProblems() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        context.insert(Transaction(title: "A", amount: 10, group: group))
        context.insert(Transaction(title: "B", amount: Decimal(string: "2.50")!, group: group))
        try context.save()

        var result = try TransferCheck.run(context)
        #expect(result.problems.isEmpty, "\(result.problems)")
        #expect(result.areas.first?.transactions == 2)
        #expect(result.areas.first?.transactionSum == Decimal(string: "12.50"))

        context.insert(Transaction(title: "ohne Bereich", amount: Decimal(string: "1.005")!))
        try context.save()
        result = try TransferCheck.run(context)
        #expect(result.problems.contains("1 Buchungen ohne Bereich"))
        #expect(result.problems.contains("1 Beträge mit mehr als zwei Nachkommastellen"))
    }
}
#endif
