import Charts
import SwiftUI

/// The month of one budget in figures that add up: counted expenses minus
/// refunds is what the budget carries, as in the overview.
struct BudgetMonthFigures: Equatable {
    /// Expenses as far as they count against the budget.
    let countedExpenses: Decimal
    let refunds: Decimal
    /// Expenses that show in the list but do not count: fixed costs when the
    /// budget leaves them out, and shares paid from a savings goal.
    let notCounted: Decimal

    var occupied: Decimal { countedExpenses - refunds }

    init(budget: Budget, transactions: [Transaction]) {
        var counted = Decimal.zero
        var all = Decimal.zero
        var refunds = Decimal.zero
        for transaction in transactions {
            switch transaction.type {
            case .expense:
                counted += budget.budgetImpact(for: transaction)
                all += abs(transaction.amount)
            case .refund:
                refunds += abs(transaction.amount)
            case .income:
                break
            }
        }
        countedExpenses = counted
        self.refunds = refunds
        notCounted = all - counted
    }
}

/// Ring with what is left, the state in words and the figures behind it.
struct BudgetSummaryView: View {
    let limit: Decimal
    let currencyCode: String
    let figures: BudgetMonthFigures
    let status: MonthlyBudgetStatus

    @ScaledMetric(relativeTo: .title) private var scaledRing = 190.0

    var body: some View {
        DesignCard {
            VStack(spacing: 14) {
                if limit > 0 {
                    ring
                    Text("\(money(figures.occupied)) von \(money(limit)) verwendet")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    StatusBadge(text: Text(status.budgetTitle), color: status.color)
                } else {
                    StatusBadge(text: Text("Kein Limit"), color: .gray)
                }
                Divider()
                AdaptiveStack {
                    value("Ausgaben", figures.countedExpenses)
                    value("Rückerstattungen", figures.refunds, color: figures.refunds > 0 ? DesignColor.refund : .primary)
                    value("Verwendet", figures.occupied, color: figures.occupied < 0 ? DesignColor.ok : .primary)
                }
                if figures.notCounted > 0 {
                    Text("Nicht angerechnet: \(figures.notCounted, format: .currency(code: currencyCode)) aus Fixkosten oder Sparzielen")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var ring: some View {
        let remaining = limit - figures.occupied
        let side = min(scaledRing, 260)

        return ProgressRing(progress: figures.occupied.progress(of: limit), color: status.color, lineWidth: 16) {
            VStack(spacing: 2) {
                Text(abs(remaining), format: .currency(code: currencyCode))
                    .font(.title2.weight(.bold).monospacedDigit())
                Text(remaining >= 0 ? String(localized: "noch frei") : String(localized: "drüber"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .combine)
    }

    private func value(_ title: LocalizedStringKey, _ amount: Decimal, color: Color = .primary) -> some View {
        StatValue(
            title: Text(title),
            value: Text(amount, format: .currency(code: currencyCode)),
            color: color
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func money(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: currencyCode))
    }
}

/// Bars for the months up to the chosen one, with the limit of each month as a line.
struct BudgetHistoryCard: View {
    let history: [BudgetMonthAmount]
    let currencyCode: String
    /// The state of a month.
    let status: (BudgetMonthAmount) -> MonthlyBudgetStatus
    let accent: Color

    /// The limit if it is the same in every month shown.
    private var commonLimit: Decimal? {
        guard let limit = history.first?.limit, limit > 0,
              history.allSatisfy({ $0.limit == limit }) else { return nil }
        return limit
    }

    @ScaledMetric(relativeTo: .caption) private var scaledHeight = 160.0

    private func money(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: currencyCode))
    }

    var body: some View {
        DesignCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Letzte Monate")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Chart {
                    ForEach(history) { entry in
                        BarMark(
                            x: .value("Monat", entry.month.formatted(.dateTime.month(.abbreviated))),
                            y: .value("Ausgaben", max(entry.used, 0)),
                            width: .ratio(0.45)
                        )
                        .foregroundStyle((entry.limit > 0 ? status(entry).color : accent).gradient)
                        .cornerRadius(5)
                        .accessibilityLabel(entry.month.formatted(.dateTime.month(.wide).year()))
                        .accessibilityValue(entry.used.formatted(.currency(code: currencyCode)))
                    }
                    if let limit = commonLimit {
                        RuleMark(y: .value("Limit", limit))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                            .foregroundStyle(.secondary)
                            .annotation(position: .top, alignment: .leading) {
                                Text("Limit")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                    } else {
                        ForEach(history.filter { $0.limit > 0 }) { entry in
                            RectangleMark(
                                x: .value("Monat", entry.month.formatted(.dateTime.month(.abbreviated))),
                                y: .value("Limit", entry.limit),
                                width: .ratio(0.8),
                                height: .fixed(2)
                            )
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Limit")
                            .accessibilityValue(Text(verbatim: "\(entry.month.formatted(.dateTime.month(.wide).year())): \(money(entry.limit))"))
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks { _ in
                        AxisGridLine(stroke: .monthDivider)
                        AxisValueLabel()
                    }
                }
                .amountYAxis()
                .frame(height: min(scaledHeight, 260))
            }
        }
    }
}
