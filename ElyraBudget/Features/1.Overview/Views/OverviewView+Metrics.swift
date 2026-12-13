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
        BudgetPlanFigures.monthlyLimit(
            selected: selectedGroup,
            groups: budgetGroups,
            budgets: allBudgets,
            currencyCode: currencyCode,
            month: currentMonth
        )
    }

    func monthlyStatus(used: Decimal) -> MonthlyBudgetStatus {
        MonthlyBudgetStatus.resolve(
            used: used,
            limit: monthlyLimit,
            greenThreshold: greenThreshold,
            orangeThreshold: orangeThreshold
        )
    }

    func statusTitle(_ status: MonthlyBudgetStatus) -> LocalizedStringKey {
        switch status {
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

    /// Newest first.
    var transactionsOfMonth: [Transaction] {
        visibleTransactions
            .filter { $0.date.isInSameMonth(as: selectedDate) }
            .sorted { $0.date > $1.date }
    }

    /// What the month's bookings take from each budget.
    func budgetUsage(_ monthTransactions: [Transaction]) -> [UUID: Decimal] {
        monthTransactions.reduce(into: [:]) { result, transaction in
            guard let budget = transaction.budget else { return }
            result[budget.id, default: 0] += budget.budgetImpact(for: transaction)
        }
    }

    func budgetSpendings(_ usage: [UUID: Decimal]) -> [OverviewBudgetSpending] {
        visibleBudgets
            .map { budget in
                OverviewBudgetSpending(
                    id: budget.id.uuidString,
                    name: budget.name,
                    amount: usage[budget.id] ?? 0,
                    color: Color(hexString: budget.iconColorHex)
                )
            }
            .filter { $0.amount > 0 }
            .sorted { $0.amount > $1.amount }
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
                        && !SkippedOccurrences.contains(payment.date, in: cost.skippedOccurrences, calendar: .autoupdatingCurrent)
                }
                .map { FixedCostDueItem(fixedCost: cost, dueDate: $0.date, amount: $0.amount) }
            }
            .sorted { $0.dueDate < $1.dueDate }
    }

    /// Savings show how things stand today, whatever month is chosen, so the
    /// figures are the ones of the savings screen.
    var visibleSavingsGoals: [SavingsGoal] {
        SavingsFigures.counted(savingsGoals, selected: selectedGroup, currencyCode: currencyCode)
    }

    /// The colour of the shown area, for the heads that lead to its figures.
    var areaColor: Color {
        selectedGroup.map { Color(hexString: $0.iconColorHex) } ?? accentColor
    }

    /// The three tightest budgets: used up first, then by how full they are.
    func overviewBudgets(_ usage: [UUID: Decimal]) -> [Budget] {
        Array(visibleBudgets.sorted { lhs, rhs in
            let lhsUsage = usage[lhs.id] ?? 0
            let rhsUsage = usage[rhs.id] ?? 0
            let lhsIsOverLimit = lhs.limit > 0 && lhsUsage >= lhs.limit
            let rhsIsOverLimit = rhs.limit > 0 && rhsUsage >= rhs.limit
            let lhsProgress = lhsUsage.progress(of: lhs.limit)
            let rhsProgress = rhsUsage.progress(of: rhs.limit)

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

    /// The two next goals. Reserves have no progress to show.
    var overviewSavingsGoals: [SavingsGoal] {
        Array(visibleSavingsGoals.filter { $0.targetAmount != nil }.sorted { lhs, rhs in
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
        }.prefix(2))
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
