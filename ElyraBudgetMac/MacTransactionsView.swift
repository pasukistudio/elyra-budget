import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct MacTransactionsView: View {
    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(sort: \Transaction.date, order: .reverse, animation: .snappy) private var allTransactions: [Transaction]
    @Environment(\.undoManager) private var undoManager
    @Environment(\.areaCurrency) private var currency
    @State private var type: TransactionType?
    @State private var sortOrder = [KeyPathComparator(\Transaction.date, order: .reverse)]
    @State private var removing: [Transaction] = []
    @State private var deleteFailed = false

    let area: BudgetGroup?

    /// Eine Suche geht durch alle Monate.
    private var rows: [Transaction] {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        return allTransactions.filter { transaction in
            guard inArea(transaction.effectiveGroup, area),
                  type == nil || transaction.type == type else { return false }
            guard query.isEmpty else {
                return transaction.title.localizedStandardContains(query)
                    || transaction.note.localizedStandardContains(query)
                    || (transaction.budget?.name.localizedStandardContains(query) ?? false)
            }
            return model.allMonths || transaction.date.isInSameMonth(as: model.month, calendar: .current)
        }
        .sorted(using: sortOrder)
    }

    private var deletionText: String {
        guard removing.count > 1 else { return removing.first?.deletionMessage ?? "" }
        var text = String(localized: "\(removing.count) Buchungen werden gelöscht.")
        if removing.contains(where: { $0.savingsContributionID != nil || $0.roundUpSavingsContributionID != nil }) {
            text += String(localized: " Die zugehörigen Einzahlungen in Sparziele werden entfernt.")
        }
        return text
    }

    var body: some View {
        @Bindable var model = model
        let rows = rows
        Table(rows, selection: $model.transactionSelection, sortOrder: $sortOrder) {
            TableColumn("Datum", value: \.date) {
                Text($0.date.formatted(date: .abbreviated, time: .omitted))
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 110, max: 150)
            TableColumn("Titel", value: \.title) { transaction in
                VStack(alignment: .leading, spacing: 1) {
                    Text(transaction.title)
                    if !transaction.note.isEmpty {
                        Text(transaction.note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            TableColumn("Budget", value: \.macBudgetName) { transaction in
                if let budget = transaction.budget {
                    MacBudgetLabel(budget: budget)
                }
            }
            .width(min: 120, ideal: 180)
            TableColumn("Betrag", value: \.amount) {
                MacAmountText(transaction: $0)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 100, ideal: 120, max: 160)
            .alignment(.trailing)
        }
        .alternatingRowBackgrounds(rows.isEmpty ? .disabled : .enabled)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !rows.isEmpty { statusBar(rows) }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if ids.count == 1, let transaction = transactions(ids).first {
                Button("Bearbeiten …") { model.sheet = .transaction(transaction) }
                Button("Duplizieren") { duplicate(transaction) }
                Divider()
            }
            if !ids.isEmpty {
                Button("Löschen …", role: .destructive) { removing = transactions(ids) }
            }
        } primaryAction: { ids in
            if let transaction = transactions(ids).first { model.sheet = .transaction(transaction) }
        }
        .onDeleteCommand { removing = transactions(model.transactionSelection) }
        .overlay {
            if rows.isEmpty {
                if model.search.isEmpty {
                    ContentUnavailableView(
                        "Keine Buchungen", systemImage: "list.bullet.rectangle",
                        description: Text("Lege mit ⌘N eine Buchung an.")
                    )
                } else {
                    ContentUnavailableView.search(text: model.search)
                }
            }
        }
        .searchable(text: $model.search, isPresented: $model.searchPresented, prompt: "Titel, Notiz oder Budget")
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Art", selection: $type) {
                        Text("Alle Arten").tag(TransactionType?.none)
                        ForEach(TransactionType.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    .pickerStyle(.inline)
                    Toggle("Alle Monate", isOn: $model.allMonths)
                } label: {
                    Label("Filter", systemImage: type == nil && !model.allMonths
                          ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                }
                .help("Filter")
            }
        }
        .confirmationDialog(
            removing.count == 1 ? "Buchung löschen?" : "Buchungen löschen?",
            isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } })
        ) {
            Button("Löschen", role: .destructive) { delete(removing) }
        } message: {
            Text(deletionText)
        }
        .alert("Speichern fehlgeschlagen", isPresented: $deleteFailed) {}
    }

    /// Anzahl und Summe, wie die Statusleiste im Finder.
    private func statusBar(_ rows: [Transaction]) -> some View {
        let selected = rows.filter { model.transactionSelection.contains($0.id) }
        let counted = selected.count > 1 ? selected : rows
        let sum = counted.reduce(Decimal(0)) { $0 + $1.signedAmount }
        return HStack(spacing: 6) {
            Text(selected.count > 1
                 ? String(localized: "\(selected.count) ausgewählt")
                 : String(localized: "Anzahl: \(rows.count)"))
            Text(verbatim: "·")
            Text("Summe")
            MacRollingAmount(value: sum, currency: currency)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func transactions(_ ids: Set<UUID>) -> [Transaction] {
        allTransactions.filter { ids.contains($0.id) }
    }

    private func duplicate(_ transaction: Transaction) {
        do {
            try MacDuplicate.run(transaction, context: context)
            // Die Kopie hat das heutige Datum.
            model.month = .now
        } catch {
            deleteFailed = true
        }
    }

    private func delete(_ transactions: [Transaction]) {
        do {
            try MacUndo.delete(transactions, context: context, undo: undoManager)
        } catch {
            deleteFailed = true
        }
        model.transactionSelection = []
        removing = []
    }
}

/// Budget in der Tabelle; in der ausgewählten Zeile ohne eigene Farbe.
private struct MacBudgetLabel: View {
    @Environment(\.backgroundProminence) private var prominence
    let budget: Budget

    var body: some View {
        Label {
            Text(budget.name)
        } icon: {
            Image(systemName: budget.iconName)
                .foregroundStyle(prominence == .increased ? Color.white : Color(hexString: budget.iconColorHex))
                .frame(width: 18)
        }
    }
}

/// Eine neue Buchung mit denselben Angaben, mit heutigem Datum.
@MainActor
enum MacDuplicate {
    static func run(_ transaction: Transaction, context: ModelContext) throws {
        try SwiftDataTransactionRepository(modelContext: context).create(
            TransactionDraft(
                title: transaction.title,
                // Ohne den Aufrundungsbetrag; die neue Buchung rundet selbst.
                amount: transaction.roundUpOriginalAmount ?? transaction.amount,
                date: .now, note: transaction.note, type: transaction.type,
                budget: transaction.budget?.ifActive, group: transaction.effectiveGroup
            ),
            roundUp: context.roundUp()
        )
    }
}

extension Transaction {
    var macBudgetName: String { budget?.name ?? "" }
}

extension ModelContext {
    func roundUp() throws -> RoundUpContext {
        RoundUpContext(
            savingsGoals: try fetch(FetchDescriptor<SavingsGoal>()),
            contributions: try fetch(FetchDescriptor<SavingsContribution>())
        )
    }
}
