import SwiftUI

/// One entry that waits to be booked: what, how much, and the button that
/// books it on its due date.
struct DueFixedCostRow: View {
    let item: FixedCostDueItem
    let currencyCode: String
    let book: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let date = FixedCostFigures.dateText(item.dueDate)
        AdaptiveStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.fixedCost.title)
                    .font(.body.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(DesignColor.warn.readable)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            Button("Am \(date) buchen", action: book)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                // One line beside the title; it may wrap with large type.
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                .accessibilityIdentifier("fixedcost-book")
                .accessibilityHint(item.fixedCost.title)
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        let money = item.amount.formatted(.currency(code: currencyCode))
        return FixedCostFigures.isOverdue(item.dueDate)
            ? String(localized: "\(money) · überfällig")
            : money + " · " + String(localized: "heute fällig")
    }
}

/// A fixed cost in a list: symbol of its budget, rhythm, next date, amount.
/// Paused and paid off installment plans keep their bar.
struct FixedCostRow: View {
    let fixedCost: FixedCost
    let figures: FixedCostFigures
    let currencyCode: String

    var body: some View {
        let plan = figures.schedule(of: fixedCost)
        VStack(alignment: .leading, spacing: 8) {
            MoneyRow(
                symbol: fixedCost.budget?.iconName ?? "calendar.badge.clock",
                color: fixedCost.budget.map { Color(hexString: $0.iconColorHex) } ?? DesignColor.fixedCost,
                title: Text(fixedCost.title),
                subtitle: subtitle(plan),
                amount: Text(figures.amount(of: fixedCost), format: .currency(code: currencyCode))
            )
            if let plan {
                ProgressBar(progress: InstallmentText.progress(plan), color: DesignColor.fixedCost)
            }
        }
        .opacity(fixedCost.isCurrentlyPaused() ? 0.6 : 1)
    }

    /// Joined without a text key of its own; overdue and overpaid in red.
    private func subtitle(_ plan: InstallmentSchedule?) -> Text {
        var first = AttributedString(
            plan.map { InstallmentText.status($0, currencyCode: currencyCode) } ?? fixedCost.frequency.title
        )
        if let plan, plan.overpaid > 0 { first.foregroundColor = .red }
        var parts = [first]
        if plan == nil, fixedCost.schedule != .fixedDay {
            parts.append(AttributedString(fixedCost.schedule.title))
        }
        if let date = figures.nextDate(of: fixedCost) {
            let dateText = FixedCostFigures.dateText(date)
            if FixedCostFigures.isOverdue(date) {
                var overdue = AttributedString(String(localized: "\(dateText) · überfällig"))
                overdue.foregroundColor = .red
                parts.append(overdue)
            } else {
                parts.append(AttributedString(dateText))
            }
        }
        var line = parts[0]
        for part in parts.dropFirst() {
            line += AttributedString(" · ") + part
        }
        return Text(line)
    }
}

/// A running installment plan: rates paid, next date, what is left. Two hit
/// areas: the card opens the plan, the button books a special payment.
struct InstallmentCard: View {
    let fixedCost: FixedCost
    let figures: FixedCostFigures
    let currencyCode: String
    let open: () -> Void
    let specialPayment: () -> Void

    var body: some View {
        if let plan = figures.schedule(of: fixedCost) {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 10) {
                        MoneyRow(
                            symbol: fixedCost.budget?.iconName ?? "creditcard",
                            color: fixedCost.budget.map { Color(hexString: $0.iconColorHex) } ?? DesignColor.fixedCost,
                            title: Text(fixedCost.title),
                            subtitle: subtitle(plan),
                            amount: Text(figures.amount(of: fixedCost), format: .currency(code: currencyCode)),
                            note: Text("je Rate")
                        )
                        ProgressBar(progress: InstallmentText.progress(plan), color: DesignColor.fixedCost)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Ratenzahlung bearbeiten")

                AdaptiveStack(spacing: 8) {
                    Text(InstallmentText.status(plan, currencyCode: currencyCode))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(plan.overpaid > 0 ? Color.red : Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Sonderzahlung", action: specialPayment)
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityLabel("Sonderzahlung für \(fixedCost.title)")
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func subtitle(_ plan: InstallmentSchedule) -> Text {
        guard let date = figures.nextDate(of: fixedCost) else {
            return Text(InstallmentText.count(plan))
        }
        let dateText = FixedCostFigures.dateText(date)
        let text = plan.totalCount.map {
            String(localized: "\(plan.paidCount) von \($0) Raten · am \(dateText)")
        } ?? InstallmentText.count(plan) + " · " + dateText
        return FixedCostFigures.isOverdue(date)
            ? Text("\(text) · überfällig").foregroundStyle(.red)
            : Text(text)
    }
}
