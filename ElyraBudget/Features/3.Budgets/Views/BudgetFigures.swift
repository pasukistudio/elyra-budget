import SwiftUI

/// Sums for the card above the budget list. Only budgets with a limit count,
/// so that "used" is always a part of "planned".
nonisolated struct BudgetPlanFigures: Equatable {
    var planned = Decimal.zero
    var used = Decimal.zero

    init(_ rows: [(limit: Decimal, spent: Decimal)]) {
        for row in rows where row.limit > 0 {
            planned += row.limit
            used += row.spent
        }
    }

    /// The area's monthly budget: its own amount for the month, else the sum
    /// of the budgets. The overview counts the same way.
    @MainActor
    static func monthlyBudget(of group: BudgetGroup, budgets: [Budget], month: Date) -> Decimal {
        let configured = group.monthlyBudget(for: month)
        guard configured <= 0 else { return configured }
        return budgets
            .filter { $0.group === group && $0.countsTowardsLimit(in: month) }
            .reduce(into: Decimal.zero) { $0 += $1.limit }
    }
}

/// What a budget carried in one month.
struct BudgetMonthAmount: Identifiable, Equatable {
    let month: Date
    let used: Decimal

    var id: Date { month }

    /// The months up to the chosen one, oldest first, in one pass over the
    /// bookings.
    static func history(
        budget: Budget,
        transactions: [Transaction],
        endingAt month: Date,
        count: Int = 4,
        calendar: Calendar = .current
    ) -> [BudgetMonthAmount] {
        let last = MonthStripWindow.start(of: month, calendar: calendar)
        let months = (0..<count).reversed().map {
            MonthStripWindow.month(-$0, from: last, calendar: calendar)
        }
        var used: [Date: Decimal] = [:]
        for transaction in transactions {
            let start = MonthStripWindow.start(of: transaction.date, calendar: calendar)
            used[start, default: 0] += budget.budgetImpact(for: transaction)
        }
        return months.map { BudgetMonthAmount(month: $0, used: used[$0] ?? 0) }
    }
}

/// State of a single budget, with the thresholds of its area.
extension MonthlyBudgetStatus {
    static func of(
        _ budget: Budget,
        spent: Decimal,
        settings: UserSettings?
    ) -> MonthlyBudgetStatus {
        of(used: spent, limit: budget.limit, group: budget.group, settings: settings)
    }

    static func of(
        used: Decimal,
        limit: Decimal,
        group: BudgetGroup?,
        settings: UserSettings?
    ) -> MonthlyBudgetStatus {
        resolve(
            used: used,
            limit: limit,
            greenPercent: group?.greenBudgetThreshold ?? settings?.greenBudgetThreshold ?? 70,
            orangePercent: group?.orangeBudgetThreshold ?? settings?.orangeBudgetThreshold ?? 100
        )
    }

    /// Says in words what the colour of a bar says.
    var budgetTitle: String {
        switch self {
        case .noLimit: String(localized: "Kein Limit")
        case .green: String(localized: "Im grünen Bereich")
        case .orange, .warning: String(localized: "Achte auf dein Budget")
        case .exhausted: String(localized: "Budget ausgeschöpft")
        case .exceeded: String(localized: "Budget überschritten")
        }
    }
}
