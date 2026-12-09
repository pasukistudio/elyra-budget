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

struct BudgetSummaryView: View {
    let budget: Budget
    let budgetColor: Color
    let currencyCode: String
    let figures: BudgetMonthFigures
    let remainingAmount: Decimal
    let visualProgress: Double
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            header
            HStack(alignment: .top, spacing: 16) {
                value(title: "Ausgaben", amount: figures.countedExpenses, alignment: .leading, color: .primary)
                Spacer()
                value(title: "Rückerstattungen", amount: figures.refunds, alignment: .trailing, color: figures.refunds > 0 ? .green : .primary)
            }
            if figures.notCounted > 0 {
                Text("Nicht angerechnet: \(figures.notCounted, format: .currency(code: currencyCode)) aus Fixkosten oder Sparzielen")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Divider()
            HStack(alignment: .top, spacing: 16) {
                value(title: "Gesamt belegt", amount: figures.occupied, alignment: .leading, color: figures.occupied < 0 ? .green : .primary, prominent: true)
                Spacer()
                if budget.limit > 0 {
                    value(title: "Verbleibend", amount: remainingAmount, alignment: .trailing, color: remainingAmount < 0 ? .red : budgetColor, prominent: true)
                }
            }
            if budget.limit > 0 {
                VStack(spacing: 7) {
                    ProgressView(value: visualProgress)
                        .tint(remainingAmount < 0 ? .red : budgetColor)
                    HStack {
                        Text("Limit")
                        Spacer()
                        Text(budget.limit, format: .currency(code: currencyCode))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 16)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(budgetColor.opacity(0.14))
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: budget.iconName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(budgetColor)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(budget.name).font(.title3.bold()).lineLimit(1)
                Text("Budgetübersicht").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onEdit) {
                Label("Bearbeiten", systemImage: "pencil")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(budgetColor)
            .accessibilityLabel("Budget bearbeiten")
        }
    }

    private func value(title: LocalizedStringKey, amount: Decimal, alignment: HorizontalAlignment, color: Color, prominent: Bool = false) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(amount, format: .currency(code: currencyCode))
                .font(prominent ? .title3.bold() : .headline)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}
