import Charts
import SwiftData
import SwiftUI

struct MacOverviewView: View {
    @Environment(MacModel.self) private var model
    @Environment(\.areaCurrency) private var currency
    @Environment(\.modelContext) private var context
    @Environment(\.undoManager) private var undoManager
    @Query private var savingsGoals: [SavingsGoal]
    @Query(sort: \Transaction.date, order: .reverse) private var allTransactions: [Transaction]
    @Query(sort: \Budget.sortOrder) private var allBudgets: [Budget]
    @Query(sort: \FixedCost.createdAt) private var allFixedCosts: [FixedCost]
    @Query private var settings: [UserSettings]

    let area: BudgetGroup?

    private var transactions: [Transaction] {
        allTransactions.filter { inArea($0.effectiveGroup, area) }
    }
    private var monthTransactions: [Transaction] {
        transactions.filter { $0.date.isInSameMonth(as: model.month, calendar: .current) }
    }
    private var budgets: [Budget] {
        allBudgets.filter { inArea($0.group, area) && $0.countsTowardsLimit(in: model.month) }
    }
    private var income: Decimal {
        monthTransactions.filter { $0.type == .income }.reduce(0) { $0 + $1.signedAmount }
    }
    private var spent: Decimal {
        monthTransactions.reduce(0) { $0 + $1.effectiveBudgetImpact }
    }
    private var monthlyBudget: Decimal {
        guard let area else { return 0 }
        return BudgetPlanFigures.monthlyBudget(of: area, budgets: allBudgets, month: model.month)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Grid(horizontalSpacing: 16, verticalSpacing: 16) {
                    GridRow {
                        summary("Einnahmen", money(income, currency), "arrow.down.circle", .primary)
                        summary("Ausgaben", money(spent, currency), "arrow.up.circle", .primary)
                        summary("Saldo", money(income - spent, currency), "equal.circle", .primary)
                        if monthlyBudget > 0 {
                            summary(
                                spent > monthlyBudget ? "Über dem Budget" : "Noch verfügbar",
                                money(abs(monthlyBudget - spent), currency), "gauge.with.dots.needle.50percent",
                                status.color
                            )
                        }
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    budgetCard
                    VStack(spacing: 16) {
                        historyCard
                        dueCard
                        recentCard
                    }
                }
            }
            .padding(20)
        }
    }

    private var status: MonthlyBudgetStatus {
        .of(used: spent, limit: monthlyBudget, group: area, settings: settings.first)
    }

    private func summary(_ title: LocalizedStringKey, _ value: String, _ symbol: String, _ tint: Color) -> some View {
        MacCard {
            Label(title, systemImage: symbol)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .symbolRenderingMode(.monochrome)
            Text(value)
                .font(.system(.title, design: .rounded, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    private var budgetCard: some View {
        MacCard(title: "Budgets", fills: false) {
            if budgets.isEmpty {
                Text("Noch keine Budgets").foregroundStyle(.secondary)
            }
            ForEach(budgets) { budget in
                Button {
                    model.budgetSelection = budget.id
                    model.section = .budgets
                } label: {
                    MacBudgetRow(budget: budget, month: model.month, transactions: monthTransactions)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private struct MonthTotal: Identifiable {
        let month: Date
        let kind: String
        let amount: Double
        var id: String { "\(month.timeIntervalSinceReferenceDate)-\(kind)" }
    }

    /// Einnahmen und Ausgaben der letzten sechs Monate.
    private var history: [MonthTotal] {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .month, for: model.month)?.start ?? model.month
        return (0..<6).reversed().flatMap { offset -> [MonthTotal] in
            let month = calendar.date(byAdding: .month, value: -offset, to: start) ?? start
            let own = transactions.filter { $0.date.isInSameMonth(as: month, calendar: calendar) }
            let income = own.filter { $0.type == .income }.reduce(Decimal(0)) { $0 + $1.signedAmount }
            let spent = own.reduce(Decimal(0)) { $0 + $1.effectiveBudgetImpact }
            return [
                MonthTotal(month: month, kind: String(localized: "Einnahmen"), amount: NSDecimalNumber(decimal: income).doubleValue),
                MonthTotal(month: month, kind: String(localized: "Ausgaben"), amount: NSDecimalNumber(decimal: spent).doubleValue)
            ]
        }
    }

    private var historyCard: some View {
        MacCard(title: "Verlauf") {
            Chart(history) { item in
                BarMark(
                    x: .value("Monat", item.month, unit: .month),
                    y: .value("Betrag", item.amount)
                )
                .foregroundStyle(by: .value("Art", item.kind))
                .position(by: .value("Art", item.kind))
                .cornerRadius(3)
            }
            .chartForegroundStyleScale([
                String(localized: "Einnahmen"): DesignColor.ok,
                String(localized: "Ausgaben"): Color.secondary.opacity(0.6)
            ])
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                }
            }
            .frame(height: 160)
        }
    }

    @ViewBuilder
    private var dueCard: some View {
        // Fällig ist, was heute fällig ist: nur im laufenden Monat zeigen.
        let due = model.isCurrentMonth ? FixedCostScheduler.pendingManualBookings(
            fixedCosts: allFixedCosts.filter { inArea($0.group, area) },
            transactions: allTransactions
        ) : []
        if !due.isEmpty {
            MacCard(title: "Fällig") {
                ForEach(due.prefix(4)) { item in
                    HStack {
                        Text(item.fixedCost.title)
                        Spacer()
                        Text(money(item.amount, currency)).monospacedDigit()
                        Button("Buchen") {
                            try? MacUndo.book([item], savingsGoals: savingsGoals, context: context, undo: undoManager)
                        }
                    }
                }
                if due.count > 4 {
                    Text("und \(due.count - 4) weitere").foregroundStyle(.secondary)
                }
                Button("Zu den Fixkosten") { model.section = .fixedCosts }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
            }
        }
    }

    private var recentCard: some View {
        MacCard(title: "Zuletzt") {
            if monthTransactions.isEmpty {
                Text("Keine Buchungen in diesem Monat").foregroundStyle(.secondary)
            }
            ForEach(Array(monthTransactions.prefix(5))) { transaction in
                Button {
                    model.sheet = .transaction(transaction)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(transaction.title)
                            Text(transaction.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        MacAmountText(transaction: transaction)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct MacAmountText: View {
    @Environment(\.areaCurrency) private var currency
    let transaction: Transaction

    var body: some View {
        Text(money(transaction.signedAmount, currency))
            .monospacedDigit()
            .foregroundStyle(transaction.type == .expense ? Color.primary : DesignColor.ok)
    }
}
