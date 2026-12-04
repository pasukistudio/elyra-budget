import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func sharedAreaReceiptNamesCannotLeaveTheReceiptFolder() throws {
        let source = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let group = BudgetGroup(name: "Geteilt")
        source.mainContext.insert(group)
        let names = ["../../Library/x.jpg", "a/b.jpg", "..", "", "beleg.jpg"]
        for (index, name) in names.enumerated() {
            let transaction = Transaction(title: "Beleg \(index)", amount: 1, group: group)
            transaction.receiptFilename = name
            source.mainContext.insert(transaction)
        }
        try source.mainContext.save()
        let encoded = try SharedBudgetAreaSnapshot(group: group).encodedData()
        let snapshot = try SharedBudgetAreaSnapshot.decode(encoded)

        let target = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        _ = try snapshot.apply(to: target.mainContext)

        let imported = try target.mainContext.fetch(FetchDescriptor<Transaction>())
        #expect(imported.count == names.count)
        for transaction in imported {
            let name = try #require(transaction.receiptFilename)
            #expect(TransactionReceiptService.isSafeFilename(name))
        }
        // A name that is already fine stays as it is.
        #expect(imported.contains { $0.receiptFilename == "beleg.jpg" })
    }
}
