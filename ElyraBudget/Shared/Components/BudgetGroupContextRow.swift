import SwiftUI

struct BudgetGroupContextRow: View {
    let group: BudgetGroup?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        AdaptiveStack {
            Text("Bereich")
                .foregroundStyle(Color.primary)
            if !typeSize.isAccessibilitySize { Spacer() }

            if let group {
                Text(verbatim: "\(group.name) · \(group.currencyRawValue)")
                    .foregroundStyle(.secondary)
            } else {
                Text("Kein Bereich")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            group.map { String(localized: "Bereich \($0.name)") } ?? String(localized: "Kein Bereich")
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
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("area-picker")
    }
}
