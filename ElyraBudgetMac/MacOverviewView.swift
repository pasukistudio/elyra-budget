import SwiftData
import SwiftUI

struct MacOverviewView: View {
    @Environment(MacModel.self) private var model
    @Environment(\.areaCurrency) private var currency
    @Environment(\.modelContext) private var context
    @Environment(\.undoManager) private var undoManager
    @Query private var savingsGoals: [SavingsGoal]
    @Query(sort: \Transaction.date, order: .reverse, animation: .snappy) private var allTransactions: [Transaction]
    @Query(sort: \Budget.sortOrder) private var allBudgets: [Budget]
    @Query(sort: \FixedCost.createdAt) private var allFixedCosts: [FixedCost]
    @Query private var settings: [UserSettings]
    @State private var failed = false

    let area: BudgetGroup?

    var body: some View {
        let figures = MacMonthFigures(
            month: model.month, area: area, transactions: allTransactions, budgets: allBudgets,
            fixedCosts: allFixedCosts, savingsGoals: savingsGoals
        )
        // Fällig ist, was heute fällig ist: nur im laufenden Monat zeigen.
        let due = model.isCurrentMonth ? FixedCostScheduler.pendingManualBookings(
            fixedCosts: allFixedCosts.filter { inArea($0.group, area) },
            transactions: allTransactions
        ) : []
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    statusCard(figures)
                    MacCard(title: "Verlauf") {
                        MacHistoryChart(
                            totals: MacMonthTotal.history(
                                allTransactions.filter { inArea($0.effectiveGroup, area) },
                                endingAt: MacMonthTotal.historyEnd(showing: model.month)
                            ),
                            currency: currency,
                            selected: model.month,
                            select: { model.month = $0 }
                        )
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 16) {
                    budgetCard(figures)
                    VStack(spacing: 16) {
                        if !due.isEmpty {
                            dueCard(due)
                                .transition(.opacity)
                        }
                        recentCard(figures.transactions)
                    }
                }
            }
            .padding(20)
            .macMotion(due.map(\.id))
        }
        .alert("Speichern fehlgeschlagen", isPresented: $failed) {}
    }

    /// Die eine Zahl, die zählt: was noch übrig ist.
    private func statusCard(_ figures: MacMonthFigures) -> some View {
        let status = MonthlyBudgetStatus.of(
            used: figures.spent, limit: figures.limit, group: area, settings: settings.first
        )
        let hasLimit = figures.limit > 0
        return MacCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if hasLimit {
                        Label(status.budgetTitle, systemImage: status.macSymbol)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(status.color)
                            .contentTransition(.opacity)
                    }
                    MacRollingAmount(
                        value: hasLimit ? abs(figures.available) : figures.spent, currency: currency
                    )
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    // Sonst verkleinert die angeglichene Kartenhöhe die Zahl.
                    .fixedSize()
                    Text(!hasLimit ? "ausgegeben in diesem Monat"
                         : figures.available < 0 ? "über dem Monatsbudget" : "noch verfügbar")
                        .foregroundStyle(.secondary)
                    if let perDay = figures.perDay, figures.available > 0 {
                        Group {
                            if perDay > 0 {
                                Text("\(money(perDay, currency)) je Resttag ohne Fixkosten")
                            } else {
                                Text("Nach den Fixkosten bleibt für die restlichen Tage nichts übrig")
                            }
                        }
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                        .padding(.top, 2)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // Die Zeile je Resttag soll den freien Platz neben dem Ring nutzen.
                .layoutPriority(1)
                Spacer(minLength: 0)
                if hasLimit {
                    MacRing(share: figures.share, color: status.color)
                        .frame(width: 108, height: 108)
                } else if area != nil {
                    Button("Monatsbudget festlegen") { model.sheet = .area(area) }
                }
            }
            Spacer(minLength: 0)
            Divider()
            HStack {
                if hasLimit {
                    fact("Monatsbudget", figures.limit)
                    fact("Ausgaben", figures.spent)
                }
                fact("Einnahmen", figures.income)
                fact("Saldo", figures.income - figures.spent)
            }
        }
    }

    private func fact(_ title: LocalizedStringKey, _ value: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            MacRollingAmount(value: value, currency: currency)
                .font(.system(.body, design: .rounded, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func budgetCard(_ figures: MacMonthFigures) -> some View {
        let budgets = allBudgets.filter { inArea($0.group, area) && $0.countsTowardsLimit(in: model.month) }
        return MacCard(title: "Budgets", fills: false) {
            if budgets.isEmpty {
                Text("Noch keine Budgets").foregroundStyle(.secondary)
            }
            ForEach(budgets) { budget in
                Button {
                    model.budgetSelection = budget.id
                    model.section = .budgets
                } label: {
                    MacBudgetRow(budget: budget, month: model.month, transactions: figures.transactions)
                }
                .buttonStyle(MacRowButtonStyle())
            }
        }
    }

    private func dueCard(_ due: [FixedCostDueItem]) -> some View {
        MacCard(title: "Fällig", fills: false) {
            ForEach(due.prefix(4)) { item in
                HStack(spacing: 10) {
                    MacIcon(
                        symbol: item.fixedCost.budget?.iconName ?? "calendar",
                        hex: item.fixedCost.budget?.iconColorHex ?? "#8E8E93"
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.fixedCost.title)
                        Text(FixedCostFigures.dateText(item.dueDate))
                            .font(.caption)
                            .foregroundStyle(FixedCostFigures.isOverdue(item.dueDate) ? DesignColor.over : .secondary)
                    }
                    Spacer()
                    Text(money(item.amount, currency)).monospacedDigit()
                    Button("Buchen") {
                        do {
                            try MacUndo.book([item], savingsGoals: savingsGoals, context: context, undo: undoManager)
                        } catch {
                            failed = true
                        }
                    }
                }
                .transition(.opacity)
            }
            if due.count > 4 {
                Text("und \(due.count - 4) weitere").foregroundStyle(.secondary)
            }
            Button("Zu den Fixkosten") { model.section = .fixedCosts }
                .buttonStyle(.borderless)
                .foregroundStyle(.tint)
        }
    }

    private func recentCard(_ transactions: [Transaction]) -> some View {
        MacCard(title: "Zuletzt", fills: false) {
            if transactions.isEmpty {
                Text("Keine Buchungen in diesem Monat").foregroundStyle(.secondary)
            }
            ForEach(Array(transactions.prefix(5))) { transaction in
                Button {
                    model.sheet = .transaction(transaction)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(transaction.title)
                            Text(transaction.localDate().formatted(date: .abbreviated, time: .omitted))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        MacAmountText(transaction: transaction)
                    }
                }
                .buttonStyle(MacRowButtonStyle())
            }
        }
    }
}

struct MacAmountText: View {
    @Environment(\.areaCurrency) private var currency
    @Environment(\.backgroundProminence) private var prominence
    let transaction: Transaction

    var body: some View {
        let amount = transaction.signedAmount
        let income = transaction.type != .expense && amount > 0
        // „+“, damit die Bedeutung nicht nur an der Farbe hängt.
        Text(income ? "+\(money(amount, currency))" : money(amount, currency))
            .monospacedDigit()
            .foregroundStyle(income && prominence != .increased ? DesignColor.ok : Color.primary)
    }
}

private extension MonthlyBudgetStatus {
    /// Zusätzlich zur Farbe, damit der Stand auch ohne sie erkennbar ist.
    var macSymbol: String {
        switch self {
        case .noLimit: "circle.dashed"
        case .green: "checkmark.circle.fill"
        case .orange, .warning: "exclamationmark.triangle.fill"
        case .exhausted, .exceeded: "exclamationmark.octagon.fill"
        }
    }
}
