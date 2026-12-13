import Charts
import SwiftUI

// Berechnete Werte der Übersicht (Monatsbudget, Ausgaben, Schwellen).
extension OverviewView {
    var visibleBudgets: [Budget] {
        budgets.filter { budget in
            AreaScope.contains(budget.group, selected: selectedGroup, currencyCode: currencyCode)
        }
    }

    var visibleTransactions: [Transaction] {
        transactions.filter { transaction in
            AreaScope.contains(transaction.effectiveGroup, selected: selectedGroup, currencyCode: currencyCode)
        }
    }

    var currentMonth: Date { selectedDate }

    var monthlyLimit: Decimal {
        if let selectedGroup {
            return effectiveMonthlyBudget(for: selectedGroup)
        }

        // Without an area only those in the shown currency are added up.
        var total = budgetGroups.filter { $0.currencyRawValue == currencyCode }.reduce(into: Decimal.zero) { result, group in
            result += effectiveMonthlyBudget(for: group)
        }

        total += limitBudgets
            .filter { $0.group == nil }
            .reduce(into: Decimal.zero) { $0 += $1.limit }
        return total
    }

    /// Budgets whose limits make up the month, see `countsTowardsLimit`.
    var limitBudgets: [Budget] {
        allBudgets.filter { budget in
            (AreaScope.contains(budget.group, selected: selectedGroup, currencyCode: currencyCode))
                && budget.countsTowardsLimit(in: currentMonth)
        }
    }

    func effectiveMonthlyBudget(for group: BudgetGroup) -> Decimal {
        let configured = group.monthlyBudget(for: currentMonth)
        guard configured <= 0 else { return configured }

        return allBudgets
            .filter { $0.group === group && $0.countsTowardsLimit(in: currentMonth) }
            .reduce(into: Decimal.zero) { $0 += $1.limit }
    }

    var monthlyUsed: Decimal {
        visibleTransactions
            .filter { $0.date.isInSameMonth(as: currentMonth) }
            .reduce(into: Decimal.zero) { result, transaction in
                result += transaction.budget?.budgetImpact(for: transaction)
                    ?? transaction.budgetImpact
            }
    }

    var monthlyAvailable: Decimal {
        monthlyLimit - monthlyUsed
    }

    var monthlyProgress: Double {
        guard monthlyLimit > 0 else { return 0 }
        return min(
            max(
                NSDecimalNumber(decimal: monthlyUsed).doubleValue
                    / NSDecimalNumber(decimal: monthlyLimit).doubleValue,
                0
            ),
            1
        )
    }

    var monthlyStatus: MonthlyBudgetStatus {
        MonthlyBudgetStatus.resolve(
            used: monthlyUsed,
            limit: monthlyLimit,
            greenThreshold: greenThreshold,
            orangeThreshold: orangeThreshold
        )
    }

    var statusColor: Color {
        switch monthlyStatus {
        case .noLimit: return .secondary
        case .green: return .green
        case .orange: return .orange
        case .warning, .exhausted, .exceeded: return .red
        }
    }

    var statusTitle: LocalizedStringKey {
        switch monthlyStatus {
        case .noLimit: return "Kein Monatslimit"
        case .green: return "Im grünen Bereich"
        case .orange, .warning: return "Achte auf dein Budget"
        case .exhausted: return "Budget ausgeschöpft"
        case .exceeded: return "Budget überschritten"
        }
    }

    var greenThreshold: Double {
        Double(selectedGroup?.greenBudgetThreshold ?? profiles.first?.greenBudgetThreshold ?? 70) / 100
    }

    var orangeThreshold: Double {
        Double(selectedGroup?.orangeBudgetThreshold ?? profiles.first?.orangeBudgetThreshold ?? 100) / 100
    }

    var todayTransactions: [Transaction] {
        return visibleTransactions
            .filter {
                return $0.date.isInSameMonth(as: selectedDate)
            }
            .sorted { $0.date > $1.date }
    }

    var budgetSpendings: [OverviewBudgetSpending] {
        visibleBudgets
            .map { budget in
                OverviewBudgetSpending(
                    id: budget.id.uuidString,
                    name: budget.name,
                    amount: budgetUsage(for: budget),
                    color: Color(hexString: budget.iconColorHex)
                )
            }
            .filter { $0.amount > 0 }
            .sorted { $0.amount > $1.amount }
    }

    /// Chart and list next to it show the same entries.
    var spendingSlices: [OverviewBudgetSpending] {
        OverviewBudgetSpending.limited(budgetSpendings, to: 4)
    }

    func budgetUsage(for budget: Budget) -> Decimal {
        visibleTransactions
            .filter {
                $0.budget === budget
                    && $0.date.isInSameMonth(as: currentMonth)
            }
            .reduce(.zero) { $0 + budget.budgetImpact(for: $1) }
    }

    var monthInterval: DateInterval {
        Calendar.autoupdatingCurrent.dateInterval(of: .month, for: currentMonth)
            ?? DateInterval(start: currentMonth, duration: 0)
    }

    var visibleFixedCosts: [FixedCostDueItem] {
        let bookedOccurrences = Set(
            transactions.compactMap { transaction -> String? in
                guard let fixedCostID = transaction.fixedCostID,
                      let occurrenceDate = transaction.fixedCostOccurrenceDate else {
                    return nil
                }
                return FixedCostScheduler.marker(for: fixedCostID, date: occurrenceDate)
            }
        )

        return fixedCosts
            .filter { cost in
                (AreaScope.contains(cost.group, selected: selectedGroup, currencyCode: currencyCode))
                    && cost.createdAt <= monthInterval.end
            }
            .flatMap { cost in
                // `through` includes that day; the interval ends on the
                // first of the next month.
                cost.plannedPayments(
                    from: monthInterval.start,
                    through: monthInterval.end.addingTimeInterval(-1),
                    transactions: transactions
                )
                .filter { payment in
                    let isBooked = bookedOccurrences.contains(
                        FixedCostScheduler.marker(for: cost.id, date: payment.date)
                    )
                    return !isBooked
                }
                .map { FixedCostDueItem(fixedCost: cost, dueDate: $0.date, amount: $0.amount) }
            }
            .sorted { $0.dueDate < $1.dueDate }
    }

    var visibleSavingsGoals: [SavingsGoal] {
        savingsGoals.filter { goal in
            (AreaScope.contains(goal.group, selected: selectedGroup, currencyCode: currencyCode))
                && goal.createdAt <= monthInterval.end
        }
    }

    var overviewBudgets: [Budget] {
        Array(visibleBudgets.sorted { lhs, rhs in
            let lhsUsage = budgetUsage(for: lhs)
            let rhsUsage = budgetUsage(for: rhs)
            let lhsIsOverLimit = lhs.limit > 0 && lhsUsage >= lhs.limit
            let rhsIsOverLimit = rhs.limit > 0 && rhsUsage >= rhs.limit
            let lhsProgress = lhs.limit > 0
                ? NSDecimalNumber(decimal: lhsUsage / lhs.limit).doubleValue
                : 0
            let rhsProgress = rhs.limit > 0
                ? NSDecimalNumber(decimal: rhsUsage / rhs.limit).doubleValue
                : 0

            if lhsIsOverLimit != rhsIsOverLimit {
                return lhsIsOverLimit
            }
            if lhsProgress != rhsProgress {
                return lhsProgress > rhsProgress
            }
            if lhsUsage != rhsUsage {
                return lhsUsage > rhsUsage
            }
            return lhs.sortOrder < rhs.sortOrder
        }.prefix(3))
    }

    var overviewSavingsGoals: [SavingsGoal] {
        Array(visibleSavingsGoals.sorted { lhs, rhs in
            let lhsHasDate = lhs.targetDate != nil
            let rhsHasDate = rhs.targetDate != nil
            if lhsHasDate != rhsHasDate {
                return lhsHasDate
            }
            if let lhsDate = lhs.targetDate, let rhsDate = rhs.targetDate, lhsDate != rhsDate {
                return lhsDate < rhsDate
            }
            if lhs.visualProgress != rhs.visualProgress {
                return lhs.visualProgress < rhs.visualProgress
            }
            return lhs.sortOrder < rhs.sortOrder
        }.prefix(3))
    }

    var totalSaved: Decimal {
        visibleSavingsGoals.reduce(.zero) { result, goal in
            result + goal.savedAmount(asOf: monthInterval.end.addingTimeInterval(-1))
        }
    }
}


/// Zustand des Monatsbudgets in der Übersicht.
enum MonthlyBudgetStatus: Equatable {
    /// Kein Monatslimit festgelegt.
    case noLimit
    case green
    case orange
    /// Rote Warnstufe (Orange-Schwelle erreicht), Limit noch nicht ausgeschöpft.
    case warning
    /// Genau 100 % des Limits verbraucht.
    case exhausted
    /// Mehr als 100 % des Limits verbraucht.
    case exceeded

    /// Schwellen werden abgesichert: nie negativ, Orange nie unter Grün
    /// (z. B. nach einem Sync mit vertauschten Werten).
    nonisolated static func resolve(
        used: Decimal,
        limit: Decimal,
        greenThreshold: Double,
        orangeThreshold: Double
    ) -> MonthlyBudgetStatus {
        guard limit > 0 else { return .noLimit }
        let green = max(greenThreshold, 0)
        let orange = max(orangeThreshold, green)
        if used > limit { return .exceeded }
        if used == limit { return .exhausted }
        let ratio = NSDecimalNumber(decimal: used).doubleValue
            / NSDecimalNumber(decimal: limit).doubleValue
        if ratio < green { return .green }
        if ratio < orange { return .orange }
        return .warning
    }
}
