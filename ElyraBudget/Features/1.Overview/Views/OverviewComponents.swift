import Charts
import SwiftUI

struct OverviewBudgetSpending: Identifiable {
    /// The same across updates: new identities on every update let Charts
    /// animate all sectors out and in again.
    let id: String
    let name: String
    let amount: Decimal
    let color: Color

    /// At most `count` entries; the smallest are combined into one, so the
    /// total stays complete.
    static func limited(_ spendings: [Self], to count: Int) -> [Self] {
        guard spendings.count > count else { return spendings }
        let rest = spendings.dropFirst(count - 1).reduce(Decimal.zero) { $0 + $1.amount }
        return spendings.prefix(count - 1) + [Self(id: "rest", name: String(localized: "Weitere"), amount: rest, color: .gray)]
    }
}

struct OverviewEmptyRow: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }
}

/// Ring of the budgets with their amounts below or beside it.
struct SpendingDonut: View {
    let slices: [OverviewBudgetSpending]
    let currencyCode: String
    /// Adds the share of the total behind each amount.
    var showsShare = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var total: Decimal {
        slices.reduce(.zero) { $0 + $1.amount }
    }

    var body: some View {
        let stacked = showsShare || typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(spacing: 16))
            : AnyLayout(HStackLayout(spacing: 18))

        layout {
            Chart(slices) { slice in
                SectorMark(
                    angle: .value("Ausgaben", slice.amount.asDouble),
                    innerRadius: .ratio(0.6),
                    angularInset: 2
                )
                .cornerRadius(4)
                .foregroundStyle(slice.color)
            }
            .chartLegend(.hidden)
            // Never animate the sectors: when one comes or goes, Charts can
            // compute an angle that is not a number and crashes.
            .transaction { $0.animation = nil }
            .frame(width: stacked ? 170 : 116, height: stacked ? 170 : 116)
            // The list says the same in words.
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(slices) { slice in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(slice.color)
                            .frame(width: 8, height: 8)
                        AdaptiveStack(spacing: 2) {
                            Text(slice.name)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: value(slice))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                        }
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func value(_ slice: OverviewBudgetSpending) -> String {
        let amount = slice.amount.formatted(.currency(code: currencyCode))
        guard showsShare, total > 0 else { return amount }
        let share = (slice.amount / total).asDouble
        return "\(amount) · \(share.formatted(.percent.precision(.fractionLength(0))))"
    }
}

/// Spending of the last months as small bars, the chosen month in full colour.
struct SpendingHistoryChart: View {
    let months: [AnalyticsMonth]
    let selected: Date
    let accent: Color

    var body: some View {
        Chart(months) { month in
            BarMark(
                x: .value("Monat", month.month, unit: .month),
                y: .value("Ausgaben", month.spent.asDouble),
                width: .ratio(0.5)
            )
            .cornerRadius(5)
            .foregroundStyle(month.month.isInSameMonth(as: selected) ? accent : accent.opacity(0.35))
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel("Ausgaben der letzten vier Monate")
    }
}
