import Foundation

/// Die Kennzahlen eines Monats im Bereich, für Übersicht und Menüleiste.
@MainActor
struct MacMonthFigures {
    let income: Decimal
    let spent: Decimal
    let limit: Decimal
    /// Je verbleibendem Tag; nur im laufenden Monat mit Monatsbudget.
    let perDay: Decimal?
    let transactions: [Transaction]

    var available: Decimal { limit - spent }
    var share: Double {
        limit > 0 ? NSDecimalNumber(decimal: spent / limit).doubleValue : 0
    }

    init(
        month: Date, area: BudgetGroup?, transactions all: [Transaction], budgets: [Budget],
        fixedCosts: [FixedCost], savingsGoals: [SavingsGoal]
    ) {
        let own = all.filter {
            inArea($0.effectiveGroup, area) && $0.date.isInSameMonth(as: month, calendar: .current)
        }
        transactions = own
        income = own.filter { $0.type == .income }.reduce(0) { $0 + $1.signedAmount }
        spent = own.reduce(0) { $0 + $1.effectiveBudgetImpact }
        let limit = area.map { BudgetPlanFigures.monthlyBudget(of: $0, budgets: budgets, month: month) } ?? 0
        self.limit = limit
        perDay = DayBudget(
            month: month, limit: limit, transactions: all, fixedCosts: fixedCosts,
            savingsGoals: savingsGoals, inArea: { inArea($0, area) }
        ).perRemainingDay()
    }
}
