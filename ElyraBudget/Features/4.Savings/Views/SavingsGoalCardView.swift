import SwiftData
import SwiftUI
import os

struct SavingsGoalCardView: View {
    let goal: SavingsGoal
    let currencyCode: String
    let asOf: Date
    let contribute: () -> Void

    private var savedAmount: Decimal {
        goal.savedAmount(asOf: asOf)
    }

    private var historicalProgress: Double {
        guard let target = goal.targetAmount else { return 0 }
        return savedAmount.progress(of: target)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconBadgeView(
                    iconName: goal.iconName,
                    color: Color(hexString: goal.iconColorHex),
                    size: 46
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(goal.name)
                        .font(.headline)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 3) {
                    Text(savedAmount, format: .currency(code: currencyCode))
                        .font(.headline)
                    if let target = goal.targetAmount, target > 0 {
                        Text("von \(target, format: .currency(code: currencyCode))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if goal.type == .goal {
                ProgressView(value: historicalProgress)
                    .tint(historicalProgress >= 1 ? .green : .accentColor)

                if let targetDate = goal.targetDate {
                    Text("Ziel bis \(targetDate, format: .dateTime.day().month().year())")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                if goal.automaticBooking {
                    Label("Automatisch \(goal.frequency.title.lowercased())", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Manuelle Einzahlung", systemImage: "hand.tap")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let budget = goal.budget {
                    Label(budget.name, systemImage: budget.iconName)
                        .font(.caption)
                        .foregroundStyle(Color(hexString: budget.iconColorHex))
                }

                Spacer()

                Button("Einzahlen", action: contribute)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 5)
    }

}
