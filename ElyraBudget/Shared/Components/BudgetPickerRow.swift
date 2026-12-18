import SwiftData
import SwiftUI

/// The "Budget" row of the editors: a native menu with a check mark on the
/// chosen entry, so it sits where the row is and works with VoiceOver.
struct BudgetPickerRow: View {
    let budgets: [Budget]
    @Binding var selection: Budget?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Menu {
            Picker("Budget", selection: selectionID) {
                Text("Kein Budget").tag(PersistentIdentifier?.none)
                ForEach(budgets, id: \.persistentModelID) { budget in
                    Label(budget.name, systemImage: budget.iconName)
                        .tag(Optional(budget.persistentModelID))
                }
            }
        } label: {
            AdaptiveStack {
                Text("Budget")
                    .foregroundStyle(.primary)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                value
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.secondary.opacity(0.55))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture().onEnded { closeKeyboard() })
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Budget")
        .accessibilityValue(selection?.name ?? String(localized: "Kein Budget"))
    }

    @ViewBuilder
    private var value: some View {
        if let selection {
            HStack(spacing: 7) {
                Image(systemName: selection.iconName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(hexString: selection.iconColorHex))
                Text(selection.name)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        } else {
            Text("Kein Budget")
                .foregroundStyle(.tint)
        }
    }

    private var selectionID: Binding<PersistentIdentifier?> {
        Binding(
            get: { selection?.persistentModelID },
            set: { id in
                selection = id.flatMap { id in
                    budgets.first { $0.persistentModelID == id }
                }
            }
        )
    }
}
