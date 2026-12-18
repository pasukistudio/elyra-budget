import SwiftUI

struct TransactionEditorDetailsSection<AreaRow: View>: View {
    @Binding var title: String
    var focusTitle = false
    @Binding var date: Date
    @Binding var selectedBudget: Budget?
    let budgets: [Budget]
    let footerText: String
    let cardBackground: Color
    @ViewBuilder var areaRow: AreaRow
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                TextField("Beschreibung", text: $title)
                    // Shops and names must be saved as typed.
                    .autocorrectionDisabled()
                    .focused(onAppear: focusTitle)
                    .padding(.horizontal, 17)
                    .frame(minHeight: 56)

                Divider().padding(.horizontal, 17)

                BudgetPickerRow(budgets: budgets, selection: $selectedBudget)
                    .padding(.horizontal, 17)
                    .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
                    .frame(minHeight: 56)

                Divider().padding(.horizontal, 17)

                AdaptiveStack {
                    Text("Datum")
                    if !typeSize.isAccessibilitySize { Spacer() }
                    DatePicker("", selection: $date, displayedComponents: .date)
                        .labelsHidden()
                }
                .padding(.horizontal, 17)
                .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
                .frame(minHeight: 56)

                Divider().padding(.horizontal, 17)

                areaRow
                    .padding(.horizontal, 17)
                    .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
                    .frame(minHeight: 56)
            }
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

            Text(footerText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
        }
    }
}
