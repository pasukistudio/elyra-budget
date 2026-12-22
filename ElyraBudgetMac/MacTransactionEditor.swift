import SwiftData
import SwiftUI

/// Blatt zum Erfassen und Bearbeiten einer Buchung auf dem Mac.
struct MacTransactionEditor: View {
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

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Art", selection: $type) {
                    ForEach(TransactionType.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                TextField("Titel", text: $title)
                TextField("Betrag", text: $amountText)
                DatePicker("Datum", selection: $date, displayedComponents: .date)

                if type != .income {
                    Picker("Budget", selection: $budgetID) {
                        Text("Kein Budget").tag(UUID?.none)
                        ForEach(budgets.filter { !$0.isArchived || $0.id == transaction?.budget?.id }) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                }

                TextField("Notiz", text: $note, axis: .vertical)
                    .lineLimit(2...4)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Sichern", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding()
        }
        .frame(width: 440)
        .onAppear(perform: load)
        .alert("Speichern fehlgeschlagen", isPresented: $saveFailed) {}
    }

    private func load() {
        guard let transaction else { return }
        title = transaction.title
        amountText = MacAmount.text(transaction.amount)
        date = transaction.date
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
            group: budget?.group ?? transaction?.effectiveGroup ?? groups.first { !$0.isArchived },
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
