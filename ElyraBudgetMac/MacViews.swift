import SwiftData
import SwiftUI

private func money(_ value: Decimal) -> String {
    value.formatted(.currency(code: "EUR"))
}

private func currentMonth(_ transactions: [Transaction]) -> [Transaction] {
    let calendar = Calendar.current
    return transactions.filter { calendar.isDate($0.date, equalTo: .now, toGranularity: .month) }
}

// MARK: - Übersicht

struct MacOverviewView: View {
    @Query(sort: \Transaction.date, order: .reverse) private var transactions: [Transaction]
    @Query(filter: #Predicate<Budget> { !$0.isArchived }, sort: \Budget.sortOrder) private var budgets: [Budget]

    private var monthTransactions: [Transaction] { currentMonth(transactions) }
    private var income: Decimal {
        monthTransactions.filter { $0.type == .income }.reduce(0) { $0 + $1.signedAmount }
    }
    private var spent: Decimal {
        monthTransactions.reduce(0) { $0 + $1.effectiveBudgetImpact }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    SummaryCard(title: "Einnahmen", value: money(income), symbol: "arrow.down.circle.fill", tint: .green)
                    SummaryCard(title: "Ausgaben", value: money(spent), symbol: "arrow.up.circle.fill", tint: .orange)
                    SummaryCard(title: "Übrig", value: money(income - spent), symbol: "eurosign.circle.fill", tint: .accentColor)
                }

                Text("Budgets")
                    .font(.title2.bold())
                VStack(spacing: 12) {
                    ForEach(budgets) { budget in
                        BudgetRow(budget: budget, spent: spent(in: budget))
                    }
                }
                .padding()
                .background(.background.secondary, in: .rect(cornerRadius: 12))

                Text("Zuletzt")
                    .font(.title2.bold())
                VStack(spacing: 0) {
                    ForEach(Array(transactions.prefix(6))) { transaction in
                        TransactionRow(transaction: transaction)
                        Divider()
                    }
                }
                .padding(.horizontal)
                .background(.background.secondary, in: .rect(cornerRadius: 12))
            }
            .padding(24)
        }
        .navigationTitle("Übersicht")
        .navigationSubtitle(Date.now.formatted(.dateTime.month(.wide).year()))
    }

    private func spent(in budget: Budget) -> Decimal {
        monthTransactions
            .filter { $0.budget?.id == budget.id }
            .reduce(0) { $0 + budget.budgetImpact(for: $1) }
    }
}

private struct SummaryCard: View {
    let title: LocalizedStringKey
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .foregroundStyle(tint)
                .font(.headline)
            Text(value)
                .font(.system(.title, design: .rounded, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.background.secondary, in: .rect(cornerRadius: 12))
    }
}

private struct BudgetRow: View {
    let budget: Budget
    let spent: Decimal

    private var fraction: Double {
        guard budget.limit > 0 else { return 0 }
        return min(max(NSDecimalNumber(decimal: spent / budget.limit).doubleValue, 0), 1)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: budget.iconName)
                .foregroundStyle(Color(hexString: budget.iconColorHex))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(budget.name)
                    Spacer()
                    Text(budget.limit > 0 ? "\(money(spent)) von \(money(budget.limit))" : "\(money(spent))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: fraction)
                    .tint(Color(hexString: budget.iconColorHex))
            }
        }
    }
}

private struct TransactionRow: View {
    let transaction: Transaction

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(transaction.title)
                Text(transaction.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(money(transaction.signedAmount))
                .monospacedDigit()
                .foregroundStyle(transaction.type == .income ? .green : .primary)
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Buchungen

struct MacTransactionsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Transaction.date, order: .reverse) private var transactions: [Transaction]
    @State private var editing: Transaction?
    @State private var adding = false
    @State private var deleteFailed = false
    @State private var selection: UUID?

    var body: some View {
        List(transactions, selection: $selection) { transaction in
            TransactionRow(transaction: transaction)
        }
        // Doppelklick und Kontextmenü, wie in Mac-Listen üblich.
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let transaction = transaction(ids.first) {
                Button("Bearbeiten") { editing = transaction }
                Button("Löschen", role: .destructive) { delete(transaction) }
            }
        } primaryAction: { ids in
            editing = transaction(ids.first)
        }
        .onDeleteCommand {
            if let transaction = transaction(selection) { delete(transaction) }
        }
        .navigationTitle("Buchungen")
        .toolbar {
            ToolbarItem {
                Button("Neue Buchung", systemImage: "plus") { adding = true }
                    .keyboardShortcut("n")
            }
        }
        .alert("Speichern fehlgeschlagen", isPresented: $deleteFailed) {}
        .sheet(isPresented: $adding) { MacTransactionEditor(transaction: nil) }
        .sheet(item: $editing) { MacTransactionEditor(transaction: $0) }
    }

    private func transaction(_ id: UUID?) -> Transaction? {
        transactions.first { $0.id == id }
    }

    private func delete(_ transaction: Transaction) {
        context.delete(transaction)
        do {
            try context.save()
        } catch {
            context.rollback()
            deleteFailed = true
        }
    }
}

// MARK: - Budgets

struct MacBudgetsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Budget> { !$0.isArchived }, sort: \Budget.sortOrder) private var budgets: [Budget]
    @Query private var transactions: [Transaction]
    @State private var selection: UUID?
    @State private var editing: Budget?
    @State private var adding = false
    @State private var removing: Budget?
    @State private var deleteFailed = false

    var body: some View {
        List(budgets, selection: $selection) { budget in
            BudgetRow(
                budget: budget,
                spent: currentMonth(transactions)
                    .filter { $0.budget?.id == budget.id }
                    .reduce(0) { $0 + budget.budgetImpact(for: $1) }
            )
            .padding(.vertical, 6)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let budget = budget(ids.first) {
                Button("Bearbeiten") { editing = budget }
                Button("Löschen", role: .destructive) { removing = budget }
            }
        } primaryAction: { ids in
            editing = budget(ids.first)
        }
        .onDeleteCommand { removing = budget(selection) }
        .navigationTitle("Budgets")
        .toolbar {
            ToolbarItem {
                Button("Neues Budget", systemImage: "plus") { adding = true }
                    .keyboardShortcut("n")
            }
        }
        .sheet(isPresented: $adding) { MacBudgetEditor(budget: nil) }
        .sheet(item: $editing) { MacBudgetEditor(budget: $0) }
        .confirmationDialog(
            "Budget löschen?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { budget in
            Button("Löschen", role: .destructive) { remove(budget) }
        } message: { _ in
            Text("Buchungen bleiben erhalten.")
        }
        .alert("Speichern fehlgeschlagen", isPresented: $deleteFailed) {}
    }

    private func budget(_ id: UUID?) -> Budget? {
        budgets.first { $0.id == id }
    }

    /// Gleiche Regel wie auf iOS: ein benutztes Budget wird nur beendet und
    /// ausgeblendet, damit frühere Monate bleiben.
    private func remove(_ budget: Budget) {
        do {
            try SwiftDataBudgetRepository(modelContext: context)
                .remove(budget, remaining: budgets.filter { $0.id != budget.id })
        } catch {
            deleteFailed = true
        }
    }
}

// MARK: - Sparziele

struct MacSavingsView: View {
    @Query(sort: \SavingsGoal.sortOrder) private var goals: [SavingsGoal]

    var body: some View {
        List(goals) { goal in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(goal.name)
                    Spacer()
                    Text("\(money(goal.savedAmount)) von \(money(goal.targetAmount ?? 0))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: goal.visualProgress)
            }
            .padding(.vertical, 6)
        }
        .navigationTitle("Sparziele")
    }
}

// MARK: - Fixkosten

struct MacFixedCostsView: View {
    @Query(sort: \FixedCost.dayOfMonth) private var fixedCosts: [FixedCost]

    var body: some View {
        List(fixedCosts) { cost in
            HStack {
                VStack(alignment: .leading) {
                    Text(cost.title)
                    Text("am \(cost.dayOfMonth).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(money(cost.amount))
                    .monospacedDigit()
            }
            .padding(.vertical, 4)
        }
        .navigationTitle("Fixkosten")
    }
}
