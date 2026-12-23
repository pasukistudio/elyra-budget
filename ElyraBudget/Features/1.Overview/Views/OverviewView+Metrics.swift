import Charts
import SwiftUI

// Berechnete Werte der Übersicht (Monatsbudget, Ausgaben, Schwellen).
extension OverviewView {
    var visibleBudgets: [Budget] {
        // What counts in the chosen month, also ended and deleted budgets
        // in the months they were used.
        allBudgets.filter { budget in
            budget.countsTowardsLimit(in: selectedDate)
                && AreaScope.contains(budget.group, selected: selectedGroup, currencyCode: currencyCode)
        }
    }

    var visibleTransactions: [Transaction] {
        transactions.filter { transaction in
            AreaScope.contains(transaction.effectiveGroup, selected: selectedGroup, currencyCode: currencyCode)
        }
    }

    var overviewStart: OverviewStart? {
        OverviewStart.of(
            hasBookings: !visibleTransactions.isEmpty,
            hasBudgets: budgets.contains {
                AreaScope.contains($0.group, selected: selectedGroup, currencyCode: currencyCode)
            },
            hasPlans: !visibleSavingsGoals.isEmpty || fixedCosts.contains {
                AreaScope.contains($0.group, selected: selectedGroup, currencyCode: currencyCode)
            }
        )
    }

    var currentMonth: Date { selectedDate }

    /// The day figures of a month in the shown area.
    func dayBudget(month: Date) -> DayBudget {
        DayBudget(
            month: month,
            limit: monthlyLimit,
            transactions: transactions,
            fixedCosts: fixedCosts,
            savingsGoals: savingsGoals,
            inArea: { AreaScope.contains($0, selected: selectedGroup, currencyCode: currencyCode) }
        )
    }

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
        case .noLimit: return "Kein Monatsbudget"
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
            let lhsLimit = lhs.limit(in: selectedDate)
            let rhsLimit = rhs.limit(in: selectedDate)
            let lhsIsOverLimit = lhsLimit > 0 && lhsUsage >= lhsLimit
            let rhsIsOverLimit = rhsLimit > 0 && rhsUsage >= rhsLimit
            let lhsProgress = lhsUsage.progress(of: lhsLimit)
            let rhsProgress = rhsUsage.progress(of: rhsLimit)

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
