import SwiftUI

struct TransactionEditorDetailsSection<AreaRow: View>: View {
    @Binding var title: String
    var focusTitle = false
    @Binding var date: Date
    @Binding var selectedBudget: Budget?
    @Binding var showingBudgetMenu: Bool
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

                AdaptiveStack {
                    Text("Budget")
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }

                    Button {
                        closeKeyboard()
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showingBudgetMenu.toggle()
                        }
                    } label: {
                        selectedBudgetValue
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(showingBudgetMenu ? Color.accentColor : Color.secondary.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                }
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

    @ViewBuilder
    private var selectedBudgetValue: some View {
        if let selectedBudget {
            HStack(spacing: 7) {
                Image(systemName: selectedBudget.iconName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(hexString: selectedBudget.iconColorHex))
                Text(selectedBudget.name)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } else {
            Text("Kein Budget")
                .foregroundStyle(.tint)
                .lineLimit(1)
        }
    }
}
