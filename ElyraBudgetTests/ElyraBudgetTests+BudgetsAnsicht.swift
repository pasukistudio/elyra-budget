import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func budgetViewContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func day(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func budgetPlanOnlyAddsBudgetsWithALimit() {
        let figures = BudgetPlanFigures([(limit: 100, spent: 40), (limit: 0, spent: 70), (limit: 50, spent: 60)])
        #expect(figures.planned == 150)
        #expect(figures.used == 100)
    }

    @Test func monthlyBudgetOfAnAreaFallsBackToItsBudgets() throws {
        let container = try budgetViewContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let food = Budget(name: "Essen", limit: 300, group: group)
        let other = Budget(name: "Fremd", limit: 999)
        [food, other].forEach(context.insert)

        #expect(BudgetPlanFigures.monthlyBudget(of: group, budgets: [food, other], month: day(12, 5)) == 300)

        try SwiftDataBudgetGroupRepository(modelContext: context)
            .saveMonthlyBudgets([(group: group, change: .month(1200, standard: group.standardMonthlyBudget))], month: day(12, 5))
        #expect(BudgetPlanFigures.monthlyBudget(of: group, budgets: [food, other], month: day(12, 5)) == 1200)
    }

    @Test func budgetHistoryCountsFourMonthsUpToTheChosenOne() throws {
        let container = try budgetViewContainer()
        let context = container.mainContext
        let budget = Budget(name: "Essen", limit: 300, includesFixedCosts: false)
        context.insert(budget)
        let september = Transaction(title: "Markt", amount: 40, date: day(9, 3), budget: budget)
        let december = Transaction(title: "Markt", amount: 80, date: day(12, 1), budget: budget)
        let refund = Transaction(title: "Pfand", amount: 10, date: day(12, 31), type: .refund, budget: budget)
        let fixed = Transaction(title: "Kiste", amount: 25, date: day(12, 2), budget: budget)
        fixed.fixedCostID = UUID()
        let tooOld = Transaction(title: "Alt", amount: 500, date: day(8, 31), budget: budget)
        let later = Transaction(title: "Januar", amount: 500, date: day(1, 1, year: 2027), budget: budget)
        let rows = [september, december, refund, fixed, tooOld, later]
        rows.forEach(context.insert)

        let history = BudgetMonthAmount.history(budget: budget, transactions: rows, endingAt: day(12, 12))
        #expect(history.map { Calendar.current.component(.month, from: $0.month) } == [9, 10, 11, 12])
        #expect(history.map(\.used) == [40, 0, 0, 70])
        #expect(history.last?.used == budget.spentAmount(in: day(12, 12)))
    }

    @Test func budgetStatusTakesTheThresholdsOfItsArea() throws {
        let container = try budgetViewContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        group.greenBudgetThreshold = 50
        group.orangeBudgetThreshold = 60
        context.insert(group)
        let strict = Budget(name: "Essen", limit: 100, group: group)
        let loose = Budget(name: "Frei", limit: 100)
        [strict, loose].forEach(context.insert)

        #expect(MonthlyBudgetStatus.of(strict, spent: 65, settings: nil) == .warning)
        #expect(MonthlyBudgetStatus.of(loose, spent: 65, settings: nil) == .green)
        #expect(MonthlyBudgetStatus.of(loose, spent: 101, settings: nil) == .exceeded)
    }
}
