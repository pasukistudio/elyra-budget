import SwiftData
import SwiftUI

/// Blatt zum Erfassen und Bearbeiten einer Buchung auf dem Mac.
struct MacTransactionEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Budget.sortOrder) private var budgets: [Budget]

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
        // Derselbe Leser wie auf iOS: versteht auch „1.234,50“.
        let value = AmountParser.parse(amountText, typedDecimal: Locale.current.decimalSeparator?.first)
        guard let value, value > 0 else { return nil }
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
        amountText = transaction.amount.formatted(.number.grouping(.never).precision(.fractionLength(2)))
        date = transaction.date
        type = transaction.type
        budgetID = transaction.budget?.id
        note = transaction.note
    }

    private func save() {
        guard let amount else { return }
        let budget = budgets.first { $0.id == budgetID }
        let target = transaction ?? Transaction()
        target.title = title.trimmingCharacters(in: .whitespaces)
        target.amount = amount
        target.date = date
        target.type = type
        target.budget = type == .income ? nil : budget
        target.note = note
        target.updatedAt = Date()
        if transaction == nil { context.insert(target) }
        do {
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            saveFailed = true
        }
    }
}
