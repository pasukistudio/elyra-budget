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

    @Test func transferRepairFixesWhatTheCheckRejects() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let group = BudgetGroup(name: "Persönlich")
        context.insert(group)
        context.insert(Transaction(title: "ok", amount: 10, group: group))
        // Without an area, with a third decimal place.
        context.insert(Transaction(title: "ohne Bereich", amount: Decimal(string: "1.005")!))
        // The same ID twice.
        let first = Transaction(title: "doppelt", amount: 5, group: group)
        let second = Transaction(title: "doppelt", amount: 5, group: group)
        second.id = first.id
        context.insert(first)
        context.insert(second)
        // A savings payment without a goal.
        context.insert(SavingsContribution(amount: 3))
        try context.save()
        #expect(!(try TransferCheck.run(context).problems.isEmpty))

        let report = try TransferRepair.run(context)
        #expect(report.merged == 1)
        #expect(report.assigned == 1)
        #expect(report.removed == 1)
        #expect(report.rounded == 1)
        #expect(report.summary?.contains("1 doppelte Einträge zusammengeführt") == true)
        #expect(try TransferCheck.run(context).problems.isEmpty)

        // Nothing left to repair: silent.
        let again = try TransferRepair.run(context)
        #expect(again.isEmpty && again.summary == nil)
        #expect(TransferRepair.roundedIfNeeded(Decimal(string: "2.50")!) == nil)
        #expect(TransferRepair.roundedIfNeeded(Decimal(string: "2.499")!) == Decimal(string: "2.5"))
    }
}
#endif
