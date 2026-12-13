import SwiftUI

struct BudgetGroupContextRow: View {
    let group: BudgetGroup?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        AdaptiveStack {
            Label("Budgetbereich", systemImage: "person.2")
            if !typeSize.isAccessibilitySize { Spacer() }

            if let group {
                HStack(spacing: 6) {
                    Image(systemName: group.iconName)
                        .foregroundStyle(Color(hexString: group.iconColorHex))
                    Text(group.name)
                }
                .foregroundStyle(.secondary)
            } else {
                Text("Kein Bereich")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            group.map { String(localized: "Budgetbereich \($0.name)") } ?? String(localized: "Kein Budgetbereich")
        )
    }
}

/// The area as a menu, where it can still be chosen.
struct BudgetGroupPickerRow: View {
    let group: BudgetGroup?
    let choices: [BudgetGroup]
    /// Areas that cannot be chosen, shown but dimmed.
    var blocked: Set<UUID> = []
    let choose: (BudgetGroup) -> Void

    var body: some View {
        Menu {
            ForEach(choices) { area in
                Button {
                    closeKeyboard()
                    choose(area)
                } label: {
                    Label(area.name, systemImage: area === group ? "checkmark" : area.iconName)
                }
                .disabled(blocked.contains(area.id))
            }
        } label: {
            HStack(spacing: 8) {
                BudgetGroupContextRow(group: group)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
