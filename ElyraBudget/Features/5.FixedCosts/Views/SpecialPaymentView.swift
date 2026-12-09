import SwiftData
import SwiftUI

/// An extra payment on an installment plan. The rate stays, the plan ends
/// sooner.
struct SpecialPaymentView: View {
    let fixedCost: FixedCost

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var currencyCode

    @Query(sort: [SortDescriptor<Transaction>(\.date)])
    private var transactions: [Transaction]

    @State private var amount: Decimal?
    @State private var date = Date()
    @State private var saveErrorMessage: String?

    private var plan: InstallmentSchedule? {
        InstallmentSchedule(fixedCost, transactions: transactions)
    }

    private var isValid: Bool {
        guard let amount, let plan else { return false }
        return amount > 0 && amount <= plan.open
    }

    private var hint: String? {
        guard let plan else { return nil }
        let money = { (value: Decimal) in value.formatted(.currency(code: currencyCode)) }
        guard let amount, amount > 0 else { return String(localized: "Noch offen: \(money(plan.open))") }
        if amount > plan.open { return String(localized: "Höchstens \(money(plan.open)), mehr ist nicht offen.") }
        if amount == plan.open { return String(localized: "Damit ist alles bezahlt.") }
        guard let end = InstallmentSchedule(fixedCost, transactions: transactions, additionalPayment: amount)?.endDate
        else { return nil }
        return String(localized: "Neue letzte Rate: \(end.formatted(.dateTime.day().month().year()))")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    FixedCostEditorAmountSection(amount: $amount)
                } footer: {
                    if let hint { Text(hint) }
                }
                Section {
                    DatePicker("Datum", selection: $date, in: ...Date(), displayedComponents: .date)
                }
            }
            .navigationTitle("Sonderzahlung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Buchen") { save() }.disabled(!isValid)
                }
            }
            .saveErrorAlert(message: $saveErrorMessage)
        }
    }

    private func save() {
        guard let amount else { return }
        let repository = SwiftDataFixedCostRepository(modelContext: modelContext)
        do {
            try repository.addSpecialPayment(amount, on: date, to: fixedCost)
            let costs = try repository.allFixedCosts()
            let bookings = try repository.allTransactions()
            Task {
                await FixedCostNotificationScheduler.reschedule(fixedCosts: costs, transactions: bookings)
            }
            dismiss()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }
}
