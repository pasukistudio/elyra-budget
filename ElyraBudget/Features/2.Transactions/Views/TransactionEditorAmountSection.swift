import SwiftUI

struct TransactionEditorAmountSection: View {
    @Binding var amount: Decimal?
    @Binding var selectedType: TransactionType
    let cardBackground: Color
    var focusOnAppear = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Buchungstyp", selection: $selectedType) {
                ForEach(TransactionType.allCases) { type in
                    Text(type.title).tag(type)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 15)

            Divider().padding(.horizontal, 16)

            AmountEditorField(amount: $amount, focusOnAppear: focusOnAppear)
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
    }
}
