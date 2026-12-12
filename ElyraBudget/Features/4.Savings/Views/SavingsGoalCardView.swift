import SwiftUI

/// A savings goal or a free reserve as a card. Two hit areas: the card itself
/// opens the goal, the button books a deposit.
struct SavingsGoalCardView: View {
    let goal: SavingsGoal
    let currencyCode: String
    let open: () -> Void
    let contribute: () -> Void

    var body: some View {
        let saved = goal.savedAmount
        let target = goal.targetAmount.flatMap { $0 > 0 ? $0 : nil }
        VStack(alignment: .leading, spacing: 12) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 10) {
                    MoneyRow(
                        symbol: goal.iconName,
                        color: Color(hexString: goal.iconColorHex),
                        title: Text(goal.name),
                        subtitle: subtitle,
                        amount: Text(saved, format: .currency(code: currencyCode)),
                        note: target.map { Text("von \($0.formatted(.currency(code: currencyCode)))") }
                    )
                    if goal.type == .goal, let target {
                        ProgressBar(progress: saved.progress(of: target), color: DesignColor.saving)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Sparziel öffnen")
            .accessibilityAction(named: "Einzahlen", contribute)

            AdaptiveStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(rhythm)
                    if let budget = goal.budget {
                        Label(budget.name, systemImage: budget.iconName)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                Button("Einzahlen", action: contribute)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .accessibilityLabel("In \(goal.name) einzahlen")
                    .accessibilityIdentifier("savings-deposit")
            }
        }
        .padding(.vertical, 4)
    }

    private var subtitle: Text {
        if goal.type == .reserve { return Text("Ohne festes Ziel") }
        guard let date = goal.targetDate else { return Text("Mit Zielbetrag") }
        return Text("Ziel bis \(date, format: .dateTime.day().month().year())")
    }

    private var rhythm: String {
        guard goal.automaticBooking, goal.contributionAmount > 0 else {
            return String(localized: "Manuell einzahlen")
        }
        guard goal.frequency == .monthly else { return goal.frequency.automaticTitle }
        return String(localized: "\(goal.contributionAmount.formatted(.currency(code: currencyCode))) monatlich")
    }
}
