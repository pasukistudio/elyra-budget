import SwiftUI

struct BudgetCardView: View {
    let budget: Budget
    let currencyCode: String
    let spent: Decimal
    let status: MonthlyBudgetStatus
    let showsGroupContext: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        DesignCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    IconTile(
                        symbol: budget.iconName,
                        color: Color(hexString: budget.iconColorHex),
                        size: 42
                    )
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) {
                            texts
                            trailing
                        }
                        Spacer(minLength: 0)
                    } else {
                        VStack(alignment: .leading, spacing: 2) { texts }
                            .layoutPriority(1)
                        Spacer(minLength: 8)
                        trailing
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                if budget.limit > 0 {
                    ProgressBar(progress: spent.progress(of: budget.limit), color: status.color)
                }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: DesignCard<EmptyView>.cornerRadius, style: .continuous))
    }

    @ViewBuilder private var texts: some View {
        Text(budget.name)
            .font(.headline)
            .foregroundStyle(.primary)
        if showsGroupContext, let group = budget.group {
            Text(group.name)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Text(usageText)
            .font(typeSize.isAccessibilitySize ? .subheadline.monospacedDigit() : .caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.9)
    }

    @ViewBuilder private var trailing: some View {
        if budget.limit > 0 {
            Text(remainingText)
                .font(.headline.monospacedDigit())
                .foregroundStyle(status == .green ? Color.secondary : status.color.readable)
        } else {
            Text("Kein Limit")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var usageText: String {
        guard budget.limit > 0 else {
            return String(localized: "\(money(spent)) ausgegeben")
        }
        return String(localized: "\(money(spent)) von \(money(budget.limit))")
    }

    private var remainingText: String {
        let remaining = budget.limit - spent
        return remaining >= 0
            ? String(localized: "\(money(remaining)) noch frei")
            : String(localized: "\(money(-remaining)) drüber")
    }

    private func money(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: currencyCode))
    }
}
