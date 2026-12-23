import SwiftData
import SwiftUI

/// Blatt zum Erfassen und Bearbeiten einer Buchung auf dem Mac.
struct MacTransactionEditor: View {
    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Budget.sortOrder) private var budgets: [Budget]
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]

    /// `nil` = neue Buchung.
    let transaction: Transaction?

    @State private var title = ""
    @State private var amountText = ""
    @State private var date = Date()
    @State private var type: TransactionType = .expense
    @State private var budgetID: UUID?
    @State private var note = ""
    @State private var saveFailed = false

    private var amount: Decimal? {
        guard let value = MacAmount.value(amountText), value > 0 else { return nil }
        return value
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && amount != nil
    }

    private var group: BudgetGroup? { transaction?.effectiveGroup ?? model.area(in: groups) }

    private var selectableBudgets: [Budget] {
        budgets.filter { $0.id == transaction?.budget?.id || (!$0.isArchived && inArea($0.group, group)) }
    }

    var body: some View {
        MacSheetFrame(
            title: transaction == nil ? "Neue Buchung" : "Buchung bearbeiten",
            canSave: canSave,
            hint: MissingInput.hint(
                title: title.trimmingCharacters(in: .whitespaces), amount: amount ?? 0
            ),
            save: save
        ) {
            Picker("Art", selection: $type) {
                ForEach(TransactionType.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            TextField("Titel", text: $title, prompt: Text("Erforderlich"))
            MacAmountField(title: "Betrag", text: $amountText)
            DatePicker("Datum", selection: $date, displayedComponents: .date)

            if type != .income {
                Picker("Budget", selection: $budgetID) {
                    Text("Kein Budget").tag(UUID?.none)
                    ForEach(selectableBudgets) { Text($0.name).tag(Optional($0.id)) }
                }
            }

            TextField("Notiz", text: $note, axis: .vertical)
                .lineLimit(2...4)
        }
        .onAppear(perform: load)
        .alert("Speichern fehlgeschlagen", isPresented: $saveFailed) {}
    }

    /// Vorschlag wie auf iOS: das zuletzt benutzte Budget des Bereichs.
    private var lastUsedBudgetID: UUID? {
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = 50
        let recent = (try? context.fetch(descriptor)) ?? []
        return recent.first { $0.type == .expense && inArea($0.effectiveGroup, group) && $0.budget?.ifActive != nil }?
            .budget?.id
    }

    private func load() {
        guard let transaction else {
            // Heute, in einem anderen Monat dessen letzter oder erster Tag.
            date = DayBudget.bookingDate(inMonth: model.month)
            budgetID = lastUsedBudgetID
            return
        }
        title = transaction.title
        amountText = MacAmount.text(transaction.amount)
        date = transaction.localDate()
        type = transaction.type
        budgetID = transaction.budget?.id
        note = transaction.note
    }

    /// Wie auf iOS über das Repository: es führt Sparbeiträge und
    /// Fixkosten-Termine mit und rundet auf, wenn der Bereich das vorsieht.
    private func save() {
        guard let amount else { return }
        let budget = type == .income ? nil : budgets.first { $0.id == budgetID }
        let draft = TransactionDraft(
            title: title.trimmingCharacters(in: .whitespaces),
            amount: amount,
            date: date,
            note: note,
            type: type,
            budget: budget,
            group: budget?.group ?? group,
            receiptFilename: transaction?.receiptFilename,
            receiptData: transaction?.receiptData
        )
        let repository = SwiftDataTransactionRepository(modelContext: context)
        do {
            let roundUp = RoundUpContext(
                savingsGoals: try context.fetch(FetchDescriptor<SavingsGoal>()),
                contributions: try context.fetch(FetchDescriptor<SavingsContribution>())
            )
            if let transaction {
                try repository.update(transaction, with: draft, roundUp: roundUp)
            } else {
                try repository.create(draft, roundUp: roundUp)
            }
            dismiss()
        } catch {
            context.rollback()
            saveFailed = true
        }
    }
}
