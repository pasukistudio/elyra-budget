import SwiftUI

/// Rate or number of rates, and what was paid before.
struct InstallmentEditorSection: View {
    @Binding var form: InstallmentForm
    /// Entering the number of rates is only offered for a new plan.
    let offersCount: Bool
    /// "12 Raten, letzte am …", from the editor.
    let preview: String?

    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(\.locale) private var locale

    @State private var rateText: String
    @State private var countText: String
    @State private var paidText: String

    init(form: Binding<InstallmentForm>, offersCount: Bool, preview: String?) {
        _form = form
        self.offersCount = offersCount
        self.preview = preview
        let value = form.wrappedValue
        _rateText = State(initialValue: value.rateInput.map {
            $0.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        } ?? "")
        _countText = State(initialValue: value.countInput.map(String.init) ?? "")
        _paidText = State(initialValue: value.paidBeforeCount > 0 ? String(value.paidBeforeCount) : "")
    }

    var body: some View {
        Section {
            if offersCount {
                Picker("Eingabe", selection: $form.mode) {
                    ForEach(InstallmentForm.Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if form.mode == .rate {
                row("Rate", text: $rateText, keyboard: .decimalPad)
                    .onChange(of: rateText) { _, text in
                        form.rateInput = Decimal(
                            string: text.replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
                        )
                    }
            } else {
                row("Anzahl Raten", text: $countText, keyboard: .numberPad)
                    .onChange(of: countText) { _, text in form.countInput = Int(text) }
                if let rate = form.rate {
                    LabeledContent("Rate") { Text(rate, format: .currency(code: currencyCode)) }
                }
            }
            row("Schon bezahlt", text: $paidText, keyboard: .numberPad, placeholder: "0 Raten")
                .onChange(of: paidText) { _, text in form.paidBeforeCount = max(Int(text) ?? 0, 0) }
        } header: {
            Text("Raten")
        } footer: {
            if let problem = form.problem {
                Text(problem).foregroundStyle(.red)
            } else if let preview {
                Text(preview)
            }
        }
    }

    private func row(
        _ title: String,
        text: Binding<String>,
        keyboard: UIKeyboardType,
        placeholder: String = "Eingeben"
    ) -> some View {
        LabeledContent(title) {
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(title)
        }
    }
}
