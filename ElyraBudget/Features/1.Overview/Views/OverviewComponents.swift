import SwiftUI

struct OverviewCard<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    @ViewBuilder let content: () -> Content

    init(
        title: LocalizedStringKey,
        systemImage: String,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.headline)

            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: overviewCardCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: overviewCardCornerRadius, style: .continuous)
                .stroke(.primary.opacity(0.07), lineWidth: 1)
        }
    }

    private var overviewCardCornerRadius: CGFloat {
        return 18
    }

    private var cardBackground: Color {
        Color(uiColor: .secondarySystemGroupedBackground)
    }
}

struct ProgressRingView: View {
    let progress: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.16), lineWidth: 4)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int(progress * 100))%")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
        }
        .frame(width: 42, height: 42)
        .accessibilityLabel("Fortschritt")
        .accessibilityValue("\(Int(progress * 100)) Prozent")
    }
}

struct DashboardMetric: View {
    let title: LocalizedStringKey
    let value: Decimal
    let currencyCode: String?
    let suffix: String?

    init(
        title: LocalizedStringKey,
        value: Decimal,
        currencyCode: String? = nil,
        suffix: String? = nil
    ) {
        self.title = title
        self.value = value
        self.currencyCode = currencyCode
        self.suffix = suffix
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let currencyCode {
                Text(value, format: .currency(code: currencyCode))
                    .font(.caption.weight(.semibold))
            } else {
                Text("\(NSDecimalNumber(decimal: value).doubleValue, specifier: "%.0f")\(suffix ?? "")")
                    .font(.caption.weight(.semibold))
            }
        }
    }
}

struct OverviewBudgetSpending: Identifiable {
    /// The same across updates, so an update does not replace every sector.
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

struct OverviewBudgetRow: View {
    let budget: Budget
    let transactions: [Transaction]
    let month: Date
    let currencyCode: String

    private var spent: Decimal {
        transactions
            .filter { $0.budget === budget && $0.date.isInSameMonth(as: month) }
            .reduce(.zero) { $0 + budget.budgetImpact(for: $1) }
    }
    private var remaining: Decimal? { budget.limit > 0 ? budget.limit - spent : nil }
    private var progress: Double {
        spent.progress(of: budget.limit)
    }

    var body: some View {
        let remainingAmount = remaining ?? 0
        let isWithinLimit = remainingAmount >= 0
        let accentColor = Color(hexString: budget.iconColorHex)

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                BudgetIconView(budget: budget)
                Text(budget.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                Text(spent, format: .currency(code: currencyCode))
                    .font(.subheadline.weight(.semibold))
            }

            if budget.limit > 0 {
                ProgressView(value: progress)
                    .tint(isWithinLimit ? accentColor : .red)
                Text(isWithinLimit
                     ? "Verfügbar \(remainingAmount, format: .currency(code: currencyCode))"
                     : "Über Limit \(abs(remainingAmount), format: .currency(code: currencyCode))")
                    .font(.caption)
                    .foregroundStyle(isWithinLimit ? Color.secondary : Color.red)
            } else {
                Text("Kein Limit")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
