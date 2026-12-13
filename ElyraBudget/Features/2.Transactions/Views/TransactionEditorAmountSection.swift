import SwiftUI

struct TransactionEditorAmountSection: View {
    @Binding var amount: Decimal?
    @Binding var selectedType: TransactionType
    let cardBackground: Color
    var focusOnAppear = false

    var body: some View {
        VStack(spacing: 14) {
            AmountEditorField(amount: $amount, focusOnAppear: focusOnAppear)

            Picker("Buchungstyp", selection: $selectedType) {
                ForEach(TransactionType.allCases) { type in
                    Text(type.title).tag(type)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
