import SwiftUI

/// Rate or number of rates, and what was paid before.
struct InstallmentEditorSection: View {
    @Binding var form: InstallmentForm
    /// The total is entered above; rate and problems depend on it.
    let total: Decimal?
    /// Entering the number of rates is only offered for a new plan.
    let offersCount: Bool
    /// "12 Raten, letzte am …", from the editor.
    let preview: String?
    /// What saving books right away.
    let notice: String?
    /// For an existing plan: where it stands with what is entered.
    let state: InstallmentSchedule?

    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(\.locale) private var locale

    @State private var rateText: String
    @State private var countText: String
    @State private var paidText: String

    init(
        form: Binding<InstallmentForm>,
        total: Decimal?,
        offersCount: Bool,
        preview: String?,
        notice: String?,
        state: InstallmentSchedule?
    ) {
        _form = form
        self.total = total
        self.offersCount = offersCount
        self.preview = preview
        self.notice = notice
        self.state = state
        let value = form.wrappedValue
        _rateText = State(initialValue: value.rateInput.map {
            $0.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        } ?? "")
        _countText = State(initialValue: value.countInput.map(String.init) ?? "")
        _paidText = State(initialValue: value.paidBeforeCount > 0 ? String(value.paidBeforeCount) : "")
    }

    private var entered: InstallmentForm {
        var entered = form
        entered.total = total
        return entered
    }

    var body: some View {
        Section {
            if offersCount {
                Picker("Eingabe", selection: $form.mode) {
                    ForEach(InstallmentForm.Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if form.mode == .rate {
                row("Rate", text: $rateText, keyboard: .decimalPad)
                    .onChange(of: rateText) { _, text in
                        form.rateInput = InstallmentForm.rate(
                            from: text, decimalSeparator: locale.decimalSeparator ?? "."
                        )
                    }
            } else {
                row("Anzahl Raten", text: $countText, keyboard: .numberPad)
                    .onChange(of: countText) { _, text in form.countInput = Int(text) }
                if let rate = entered.rate {
                    LabeledContent("Rate") { Text(rate, format: .currency(code: currencyCode)) }
                }
            }
            // For an existing plan the bookings are listed below it.
            row(state == nil ? "Schon bezahlt" : "Vorher bezahlt", text: $paidText, keyboard: .numberPad, placeholder: "0 Raten")
                .onChange(of: paidText) { _, text in form.paidBeforeCount = max(Int(text) ?? 0, 0) }
            if let state {
                LabeledContent("Seitdem gebucht") {
                    Text("\(InstallmentText.rates(state.bookedCount)), \(state.bookedAmount.formatted(.currency(code: currencyCode)))")
                }
                if state.specialAmount > 0 {
                    LabeledContent("Sonderzahlungen") { Text(state.specialAmount, format: .currency(code: currencyCode)) }
                }
                LabeledContent("Noch offen") { Text(state.open, format: .currency(code: currencyCode)) }
            }
        } header: {
            Text("Ratenzahlung")
        } footer: {
            if let problem = entered.problem {
                Text(problem).foregroundStyle(.red)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if let preview { Text(preview) }
                    if let notice { Text(notice).fontWeight(.semibold) }
                }
            }
        }
    }

    private func row(
        _ title: LocalizedStringKey,
        text: Binding<String>,
        keyboard: UIKeyboardType,
        placeholder: LocalizedStringKey = "Eingeben"
    ) -> some View {
        LabeledContent(title) {
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(title)
        }
    }
}
