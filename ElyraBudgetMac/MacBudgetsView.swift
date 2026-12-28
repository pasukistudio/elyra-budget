import Charts
import SwiftData
import SwiftUI

struct MacBudgetRow: View {
    @Environment(\.areaCurrency) private var currency
    @Query private var settings: [UserSettings]
    let budget: Budget
    let month: Date
    let transactions: [Transaction]

    private var spent: Decimal {
        transactions.filter { $0.budget?.id == budget.id }.reduce(0) { $0 + budget.budgetImpact(for: $1) }
    }

    var body: some View {
        let spent = spent
        let limit = budget.limit(in: month)
        let status = MonthlyBudgetStatus.of(budget, spent: spent, month: month, settings: settings.first)
        HStack(spacing: 10) {
            MacIcon(symbol: budget.iconName, hex: budget.iconColorHex)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(budget.name)
                    Spacer()
                    Text(limit > 0
                         ? String(localized: "\(money(spent, currency)) von \(money(limit, currency))")
                         : money(spent, currency))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if limit > 0 {
                    MacBar(value: NSDecimalNumber(decimal: spent / limit).doubleValue, color: status.color)
                        .accessibilityElement()
                        .accessibilityValue(status.budgetTitle)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct MacBudgetsView: View {
    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.areaCurrency) private var currency
    @Query(sort: \Budget.sortOrder) private var allBudgets: [Budget]
    @Query(sort: \Transaction.date, order: .reverse, animation: .snappy) private var transactions: [Transaction]
    @State private var removing: Budget?
    @State private var ending: Budget?
    @State private var showArchived = false
    @State private var failed = false

    let area: BudgetGroup?

    private var budgets: [Budget] {
        allBudgets.filter { inArea($0.group, area) && $0.countsTowardsLimit(in: model.month) }
    }
    private var archived: [Budget] {
        allBudgets.filter { inArea($0.group, area) && $0.isArchived && !$0.isHidden }
    }
    private var monthTransactions: [Transaction] {
        transactions.filter { $0.isInMonth(of: model.month) }
    }
    private var selected: Budget? { budgets.first { $0.id == model.budgetSelection } }

    private func hasBookingThisMonth(_ budget: Budget) -> Bool {
        !budget.transactions(in: .now, calendar: .current).isEmpty
    }

    private func others(_ budget: Budget) -> [Budget] {
        budgets.filter { $0.id != budget.id }
    }

    private func selectFirst() {
        if selected == nil { model.budgetSelection = budgets.first?.id }
    }

    var body: some View {
        list
            .modifier(MacInspector {
                if let selected {
                    detail(selected)
                        .id(selected.id)
                        .transition(.opacity)
                } else {
                    ContentUnavailableView("Kein Budget ausgewählt", systemImage: "gauge.with.dots.needle.33percent")
                }
            })
            .onAppear(perform: selectFirst)
            .onChange(of: budgets.map(\.id)) { selectFirst() }
            .toolbar {
                if !archived.isEmpty {
                    ToolbarItem {
                        Button("Beendete Budgets", systemImage: "archivebox") { showArchived.toggle() }
                            .help("Beendete Budgets")
                            .popover(isPresented: $showArchived, arrowEdge: .bottom) { archiveList }
                    }
                }
            }
            .confirmationDialog(
                "Budget löschen?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                presenting: removing
            ) { budget in
                Button("Löschen", role: .destructive) {
                    perform { try $0.remove(budget, remaining: others(budget)) }
                }
            } message: { budget in
                Text(budget.isUsed
                     ? DeletionMessage.deleteUsedBudget(name: budget.name, hasBookingThisMonth: hasBookingThisMonth(budget))
                     : DeletionMessage.budget(name: budget.name))
            }
            .confirmationDialog(
                "Budget beenden?",
                isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }),
                presenting: ending
            ) { budget in
                Button("Beenden") { perform { try $0.archive(budget, remaining: others(budget)) } }
            } message: { budget in
                Text(DeletionMessage.endBudget(name: budget.name, hasBookingThisMonth: hasBookingThisMonth(budget)))
            }
            .alert("Speichern fehlgeschlagen", isPresented: $failed) {}
    }

    private var list: some View {
        @Bindable var model = model
        let spent = budgets.reduce(Decimal(0)) { sum, budget in
            sum + monthTransactions.filter { $0.budget?.id == budget.id }
                .reduce(0) { $0 + budget.budgetImpact(for: $1) }
        }
        let planned = budgets.reduce(Decimal(0)) { $0 + $1.limit(in: model.month) }
        return List(selection: $model.budgetSelection) {
            if !budgets.isEmpty {
                Section {
                    ForEach(budgets) { budget in
                        MacBudgetRow(budget: budget, month: model.month, transactions: monthTransactions)
                            .padding(.vertical, 4)
                            .tag(budget.id)
                    }
                    .onMove { source, destination in
                        var moved = budgets
                        moved.move(fromOffsets: source, toOffset: destination)
                        perform { try $0.reorder(moved) }
                    }
                } header: {
                    HStack {
                        Text("Verplant")
                        Spacer()
                        Text(String(localized: "\(money(spent, currency)) von \(money(planned, currency))"))
                            .monospacedDigit()
                    }
                }
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let budget = budgets.first(where: { $0.id == ids.first }) {
                Button("Bearbeiten …") { model.sheet = .budget(budget) }
                if !budget.isArchived {
                    Button("Beenden …") { ending = budget }
                }
                if !budget.isHidden {
                    Divider()
                    Button("Löschen …", role: .destructive) { removing = budget }
                }
            }
        } primaryAction: { ids in
            if let budget = budgets.first(where: { $0.id == ids.first }) { model.sheet = .budget(budget) }
        }
        .onDeleteCommand { if let selected, !selected.isHidden { removing = selected } }
        .overlay {
            if budgets.isEmpty {
                ContentUnavailableView(
                    "Noch keine Budgets", systemImage: "gauge.with.dots.needle.33percent",
                    description: Text("Ein Budget zeigt, wie viel in einem Monat noch bleibt.")
                )
            }
        }
    }

    private func detail(_ budget: Budget) -> some View {
        let own = monthTransactions.filter { $0.budget?.id == budget.id }
        let history = BudgetMonthAmount.history(
            budget: budget,
            transactions: transactions.filter { $0.budget?.id == budget.id },
            endingAt: model.month, count: 6
        )
        let used = own.reduce(Decimal(0)) { $0 + budget.budgetImpact(for: $1) }
        let limit = budget.limit(in: model.month)
        // Eine durchgehende Linie nur, wenn alle Monate dasselbe Limit hatten.
        let commonLimit = history.first.map(\.limit).flatMap { first in
            first > 0 && history.allSatisfy { $0.limit == first } ? first : nil
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    MacIcon(symbol: budget.iconName, hex: budget.iconColorHex, size: 34)
                    Text(budget.name).font(.title2.bold())
                    Spacer()
                    Button("Bearbeiten …") { model.sheet = .budget(budget) }
                }
                if limit > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        MacRollingAmount(value: abs(limit - used), currency: currency)
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        Text(used > limit ? "über dem Budget" : "noch verfügbar")
                            .foregroundStyle(.secondary)
                    }
                }
                Chart {
                    ForEach(history) { item in
                        BarMark(x: .value("Monat", item.month, unit: .month),
                                y: .value("Betrag", NSDecimalNumber(decimal: item.used).doubleValue))
                            .foregroundStyle(Color(hexString: budget.iconColorHex))
                            .cornerRadius(4)
                    }
                    if let commonLimit {
                        RuleMark(y: .value("Limit", NSDecimalNumber(decimal: commonLimit).doubleValue))
                            .foregroundStyle(.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    } else {
                        ForEach(history.filter { $0.limit > 0 }) { item in
                            RectangleMark(x: .value("Monat", item.month, unit: .month),
                                          y: .value("Limit", NSDecimalNumber(decimal: item.limit).doubleValue),
                                          height: .fixed(2))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                    }
                }
                .frame(height: 140)
                .macMotion(model.month)
                Text("Buchungen").font(.headline)
                if own.isEmpty {
                    Text("Keine Buchungen in diesem Monat").foregroundStyle(.secondary)
                }
                ForEach(own) { transaction in
                    Button { model.sheet = .transaction(transaction) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(transaction.title)
                                Text(transaction.localDate().formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            MacAmountText(transaction: transaction)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(MacRowButtonStyle())
                }
            }
            .padding(20)
        }
    }

    private var archiveList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Beendete Budgets").font(.headline)
            ForEach(archived) { budget in
                HStack {
                    MacIcon(symbol: budget.iconName, hex: budget.iconColorHex, size: 22)
                    Text(budget.name)
                    Spacer()
                    Button("Fortsetzen") {
                        let position = (allBudgets.map(\.sortOrder).max() ?? -1) + 1
                        perform { try $0.restore(budget, sortOrder: position) }
                    }
                    Button("Löschen", systemImage: "trash", role: .destructive) {
                        showArchived = false
                        removing = budget
                    }
                    .labelStyle(.iconOnly)
                }
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private func perform(_ action: (SwiftDataBudgetRepository) throws -> Void) {
        do {
            try action(SwiftDataBudgetRepository(modelContext: context))
        } catch {
            failed = true
        }
    }
}
