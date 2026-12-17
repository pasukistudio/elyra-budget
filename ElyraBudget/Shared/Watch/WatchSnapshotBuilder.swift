import Foundation

/// Rechnet den Schnappschuss für die Uhr aus den Daten des Telefons. Die
/// Regeln entsprechen der Übersicht (`OverviewView+Metrics`): Monatslimit
/// des Bereichs, sonst Summe der Budgetlimits; Ausgaben mit
/// `budgetImpact`; Fixkosten zählen nur bei Budgets mit „Fixkosten
/// anrechnen".
enum WatchSnapshotBuilder {
    static func build(
        area: BudgetGroup?,
        areas: [BudgetGroup],
        budgets: [Budget],
        transactions: [Transaction],
        fixedCosts: [FixedCost] = [],
        savingsGoals: [SavingsGoal] = [],
        hasPro: Bool,
        currencyCode: String,
        greenThreshold: Int = 70,
        orangeThreshold: Int = 100,
        month: Date,
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> WatchSnapshot {
        guard hasPro else {
            return .locked(currencyCode: currencyCode, generatedAt: now)
        }

        let visibleBudgets = budgets.filter { budget in
            area == nil || budget.group === area
        }
        let activeBudgets = visibleBudgets
            .filter { $0.countsTowardsLimit(in: month, calendar: calendar) }
            .sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
        let inMonth = transactions.filter { transaction in
            transaction.date.isInSameMonth(as: month, calendar: calendar)
                && (area == nil || transaction.effectiveGroup === area)
        }

        // Limit wie in der Übersicht.
        let limitBudgets = budgets.filter { budget in
            (area == nil || budget.group === area)
                && budget.countsTowardsLimit(in: month, calendar: calendar)
        }
        func effectiveLimit(of group: BudgetGroup) -> Decimal {
            let configured = group.monthlyBudget(for: month, calendar: calendar)
            guard configured <= 0 else { return configured }
            return limitBudgets
                .filter { $0.group === group }
                .reduce(into: Decimal.zero) { $0 += $1.limit }
        }
        let limit: Decimal
        if let area {
            limit = effectiveLimit(of: area)
        } else {
            limit = areas.reduce(into: Decimal.zero) { $0 += effectiveLimit(of: $1) }
                + limitBudgets.filter { $0.group == nil }.reduce(into: Decimal.zero) { $0 += $1.limit }
        }

        let spent = inMonth.reduce(into: Decimal.zero) { result, transaction in
            result += transaction.budget?.budgetImpact(for: transaction) ?? transaction.budgetImpact
        }

        let lines = activeBudgets.map { budget -> WatchSnapshot.BudgetLine in
            let used = inMonth
                .filter { $0.budget === budget }
                .reduce(into: Decimal.zero) { $0 += budget.budgetImpact(for: $1) }
            return WatchSnapshot.BudgetLine(
                id: budget.id,
                name: budget.name,
                iconName: budget.iconName,
                colorHex: budget.iconColorHex,
                limit: budget.limit,
                spent: used,
                remaining: budget.limit > 0 ? budget.limit - used : 0,
                status: status(
                    used: used, limit: budget.limit,
                    green: Double(budget.group?.greenBudgetThreshold ?? greenThreshold) / 100,
                    orange: Double(budget.group?.orangeBudgetThreshold ?? orangeThreshold) / 100
                ),
                isEnded: budget.isArchived ? true : nil
            )
        }

        let monthStart = calendar.dateInterval(of: .month, for: month)?.start ?? month
        // Dieselbe Rechnung wie „je Resttag“ in der Übersicht.
        let days = DayBudget(
            month: month,
            now: now,
            limit: limit,
            transactions: transactions,
            fixedCosts: fixedCosts,
            savingsGoals: savingsGoals,
            inArea: { AreaScope.contains($0, selected: area, currencyCode: currencyCode) },
            calendar: calendar
        )
        var snapshot = WatchSnapshot(
            generatedAt: now,
            currencyCode: currencyCode,
            hasPro: true,
            areaID: area?.id,
            areaName: area?.name,
            monthStart: monthStart,
            limit: limit,
            spent: spent,
            remaining: limit - spent,
            status: status(
                used: spent, limit: limit,
                green: Double(greenThreshold) / 100, orange: Double(orangeThreshold) / 100
            ),
            budgets: lines
        )
        snapshot.freeForDays = limit > 0 ? days.freeForRemainingDays : nil
        snapshot.greenPercent = greenThreshold
        snapshot.orangePercent = orangeThreshold
        return snapshot
    }

    private static func status(
        used: Decimal, limit: Decimal, green: Double, orange: Double
    ) -> WatchSnapshot.Status {
        WatchSnapshot.Status(MonthlyBudgetStatus.resolve(
            used: used, limit: limit, greenThreshold: green, orangeThreshold: orange
        ))
    }
}
