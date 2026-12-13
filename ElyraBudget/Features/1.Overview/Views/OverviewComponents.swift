import Charts
import SwiftUI

struct OverviewBudgetSpending: Identifiable {
    /// The same across updates: new identities on every update let Charts
    /// animate all sectors out and in again.
    let id: String
    let name: String
    let amount: Decimal
    let color: Color
    var symbol = "questionmark"

    /// At most `count` entries; the smallest are combined into one, so the
    /// total stays complete.
    static func limited(_ spendings: [Self], to count: Int) -> [Self] {
        guard spendings.count > count else { return spendings }
        let rest = spendings.dropFirst(count - 1).reduce(Decimal.zero) { $0 + $1.amount }
        return spendings.prefix(count - 1) + [Self(id: "rest", name: String(localized: "Weitere"), amount: rest, color: .gray, symbol: "ellipsis")]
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
                    HStack(alignment: showsShare ? .center : .firstTextBaseline, spacing: showsShare ? 10 : 8) {
                        // The statistics have room for the sign of the budget.
                        if showsShare {
                            IconTile(symbol: slice.symbol, color: slice.color, size: 26)
                        } else {
                            Circle()
                                .fill(slice.color)
                                .frame(width: 8, height: 8)
                        }
                        AdaptiveStack(spacing: 2) {
                            Text(slice.name)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: value(slice))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .layoutPriority(1)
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
            .foregroundStyle(accent.gradient.opacity(month.month.isInSameMonth(as: selected) ? 1 : 0.4))
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisGridLine(stroke: .monthDivider)
                AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel("Ausgaben der letzten vier Monate")
    }
}

extension StrokeStyle {
    /// The dashed lines between the months of a chart.
    static var monthDivider: StrokeStyle { StrokeStyle(lineWidth: 0.5, dash: [3, 3]) }
}

enum AxisAmount {
    /// The label of an amount on a chart axis: words from a million on,
    /// never 1,0E7.
    static func text(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let style = FloatingPointFormatStyle<Double>.number.locale(locale)
        return abs(value) >= 1_000_000
            ? value.formatted(style.notation(.compactName))
            : value.formatted(style)
    }
}

extension View {
    func amountYAxis() -> some View {
        chartYAxis {
            AxisMarks { mark in
                AxisGridLine()
                if let value = mark.as(Double.self) {
                    AxisValueLabel(AxisAmount.text(value))
                }
            }
        }
    }
}
