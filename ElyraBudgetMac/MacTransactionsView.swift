import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct MacTransactionsView: View {
    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(sort: \Transaction.date, order: .reverse) private var allTransactions: [Transaction]
    @State private var selection: Set<UUID> = []
    @State private var search = ""
    @State private var type: TransactionType?
    @State private var allMonths = false
    @State private var sortOrder = [KeyPathComparator(\Transaction.date, order: .reverse)]
    @State private var removing: [Transaction] = []
    @State private var deleteFailed = false

    let area: BudgetGroup?

    /// Eine Suche geht durch alle Monate.
    private var rows: [Transaction] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return allTransactions.filter { transaction in
            guard inArea(transaction.effectiveGroup, area),
                  type == nil || transaction.type == type else { return false }
            guard query.isEmpty else {
                return transaction.title.localizedStandardContains(query)
                    || transaction.note.localizedStandardContains(query)
                    || (transaction.budget?.name.localizedStandardContains(query) ?? false)
            }
            return allMonths || transaction.date.isInSameMonth(as: model.month, calendar: .current)
        }
        .sorted(using: sortOrder)
    }

    var body: some View {
        let rows = rows
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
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
            TableColumn("Budget") { transaction in
                if let budget = transaction.budget {
                    Label {
                        Text(budget.name)
                    } icon: {
                        Image(systemName: budget.iconName).foregroundStyle(Color(hexString: budget.iconColorHex))
                    }
                }
            }
            .width(min: 120, ideal: 180)
            TableColumn("Betrag", value: \.amount) {
                MacAmountText(transaction: $0)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 100, ideal: 120, max: 160)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if ids.count == 1, let transaction = transactions(ids).first {
                Button("Bearbeiten …") { model.sheet = .transaction(transaction) }
                Button("Duplizieren") { duplicate(transaction) }
                Divider()
            }
            if !ids.isEmpty {
                Button("Löschen", role: .destructive) { removing = transactions(ids) }
            }
        } primaryAction: { ids in
            if let transaction = transactions(ids).first { model.sheet = .transaction(transaction) }
        }
        .onDeleteCommand { removing = transactions(selection) }
        .overlay {
            if rows.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView(
                        "Keine Buchungen", systemImage: "list.bullet.rectangle",
                        description: Text("Lege mit ⌘N eine Buchung an.")
                    )
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .searchable(text: $search, prompt: "Titel, Notiz oder Budget")
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Art", selection: $type) {
                        Text("Alle Arten").tag(TransactionType?.none)
                        ForEach(TransactionType.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    .pickerStyle(.inline)
                    Toggle("Alle Monate", isOn: $allMonths)
                } label: {
                    Label("Filter", systemImage: type == nil && !allMonths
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
            Text(removing.count == 1 ? removing[0].title : String(localized: "\(removing.count) Buchungen"))
        }
        .alert("Speichern fehlgeschlagen", isPresented: $deleteFailed) {}
    }

    private func transactions(_ ids: Set<UUID>) -> [Transaction] {
        allTransactions.filter { ids.contains($0.id) }
    }

    /// Eine neue Buchung mit denselben Angaben, mit heutigem Datum.
    private func duplicate(_ transaction: Transaction) {
        do {
            try SwiftDataTransactionRepository(modelContext: context).create(
                TransactionDraft(
                    title: transaction.title, amount: transaction.amount, date: .now, note: transaction.note,
                    type: transaction.type, budget: transaction.budget?.ifActive, group: transaction.effectiveGroup
                ),
                roundUp: context.roundUp()
            )
        } catch {
            deleteFailed = true
        }
    }

    private func delete(_ transactions: [Transaction]) {
        let repository = SwiftDataTransactionRepository(modelContext: context)
        do {
            for transaction in transactions { try repository.delete(transaction) }
        } catch {
            deleteFailed = true
        }
        selection = []
        removing = []
    }
}

extension ModelContext {
    func roundUp() throws -> RoundUpContext {
        RoundUpContext(
            savingsGoals: try fetch(FetchDescriptor<SavingsGoal>()),
            contributions: try fetch(FetchDescriptor<SavingsContribution>())
        )
    }
}
