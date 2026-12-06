import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// The report states what the overview shows as spent: refunds reduce it,
    /// and the part a savings goal paid does not count. Before, every expense
    /// counted in full and refunds were left out.
    @Test func pdfReportExpensesFollowTheOverview() throws {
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
        let budget = Budget(name: "Lebensmittel", limit: 400, group: group)
        context.insert(group)
        context.insert(budget)

        let shop = Transaction(title: "Supermarkt", amount: 100, type: .expense, budget: budget, group: group)
        let refund = Transaction(title: "Rückgabe", amount: 30, type: .refund, budget: budget, group: group)
        let covered = Transaction(title: "Sparplan", amount: 50, type: .expense, budget: budget, group: group)
        covered.savingsGoalCoveredAmount = 50
        let salary = Transaction(title: "Gehalt", amount: 2000, type: .income, group: group)
        [shop, refund, covered, salary].forEach(context.insert)

        let totals = TransactionExportService.reportTotals(of: [shop, refund, covered, salary])
        let overview = budget.spentAmount(in: .now)

        #expect(totals.income == 2000)
        #expect(totals.expenses == 70)
        #expect(totals.expenses == overview)
        withExtendedLifetime(container) {}
    }
}
