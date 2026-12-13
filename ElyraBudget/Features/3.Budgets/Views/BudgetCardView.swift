import SwiftUI

struct BudgetCardView: View {
    let budget: Budget
    let currencyCode: String
    let spent: Decimal
    let status: MonthlyBudgetStatus
    let showsGroupContext: Bool

    var body: some View {
        DesignCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    IconTile(
                        symbol: budget.iconName,
                        color: Color(hexString: budget.iconColorHex),
                        size: 40
                    )
                    AdaptiveStack(spacing: 2) {
                        VStack(alignment: .leading, spacing: 2) { texts }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        trailing
                            // The amount stays on one line; the name gives way.
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .layoutPriority(1)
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
            .font(.body.weight(.medium))
            .foregroundStyle(.primary)
        if showsGroupContext, let group = budget.group {
            Text(group.name)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Text(usageText)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var trailing: some View {
        if budget.limit > 0 {
            Text(remainingText)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(status.rowTextColor)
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
            ? String(localized: "\(money(remaining)) frei")
            : String(localized: "\(money(-remaining)) drüber")
    }

    private func money(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: currencyCode))
    }
}
