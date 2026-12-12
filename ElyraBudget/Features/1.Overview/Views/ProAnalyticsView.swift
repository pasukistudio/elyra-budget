import SwiftData
import SwiftUI

/// The statistics as a sheet, for the places that open them from outside the
/// overview. The overview itself shows the page.
struct ProAnalyticsView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserSettings]

    let selectedGroup: BudgetGroup?
    @State private var date: Date

    init(selectedDate: Date, selectedGroup: BudgetGroup?) {
        self.selectedGroup = selectedGroup
        _date = State(initialValue: selectedDate)
    }

    var body: some View {
        NavigationStack {
            AnalyticsPage(
                selectedDate: $date,
                selectedGroup: selectedGroup,
                accent: BrandColor.accent(
                    rawValue: profiles.first?.accentColorRawValue,
                    customHex: profiles.first?.customAccentHex ?? ""
                )
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
        }
    }
}

struct AnalyticsCategory: Identifiable, Equatable {
    /// The budget, or `nil` for bookings without one.
    let id: UUID?
    let name: String
    let amount: Decimal
    var colorHex: String? = nil
}

/// Income and spending of one month.
struct AnalyticsMonth: Identifiable, Equatable {
    /// The first day of the month.
    let month: Date
    let spent: Decimal
    let income: Decimal
    var id: Date { month }

    /// The months up to the one of `date`, oldest first, counted like
    /// `AnalyticsSummary`. The bookings are gone through once.
    static func history(
        transactions: [Transaction],
        endingAt date: Date,
        count: Int = 4,
        calendar: Calendar = .current
    ) -> [AnalyticsMonth] {
        func start(_ date: Date) -> Date {
            calendar.dateInterval(of: .month, for: date)?.start ?? date
        }
        let months = (0 ..< count).reversed().compactMap {
            calendar.date(byAdding: .month, value: -$0, to: start(date))
        }
        let wanted = Set(months)
        let byMonth = Dictionary(grouping: transactions.filter { wanted.contains(start($0.date)) }) {
            start($0.date)
        }
        return months.map { month in
            let summary = AnalyticsSummary(transactions: byMonth[month] ?? [])
            return AnalyticsMonth(month: month, spent: summary.spent, income: summary.income)
        }
    }
}

/// The figures of the statistics, counted the way the overview counts:
/// what a booking takes from its budget (`Budget.budgetImpact(for:)`), so
/// savings-goal shares, the fixed-cost switch and refunds agree.
struct AnalyticsSummary {
    let spent: Decimal
    let income: Decimal
    let refunds: Decimal
    let categories: [AnalyticsCategory]

    /// Income minus spending.
    var leftOver: Decimal { income - spent }

    init(transactions: [Transaction]) {
        func impact(_ transaction: Transaction) -> Decimal {
            transaction.budget?.budgetImpact(for: transaction) ?? transaction.budgetImpact
        }
        spent = transactions.reduce(.zero) { $0 + impact($1) }
        income = transactions.filter { $0.type == .income }
            .reduce(.zero) { $0 + abs($1.amount) }
        refunds = transactions.filter { $0.type == .refund }
            .reduce(.zero) { $0 + abs($1.amount) }

        // Budgets of the same name stay apart; they may sit in different areas.
        let byBudget = Dictionary(grouping: transactions) { $0.budget?.id }
        let budgets = Dictionary(
            transactions.compactMap(\.budget).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let names = budgets.values.map(\.name)
        categories = byBudget.compactMap { id, rows in
            let amount = rows.reduce(Decimal.zero) { $0 + impact($1) }
            guard amount > 0 else { return nil }
            guard let id, let budget = budgets[id] else {
                return AnalyticsCategory(id: nil, name: String(localized: "Ohne Budget"), amount: amount)
            }
            var name = budget.name
            if names.filter({ $0 == budget.name }).count > 1, let area = budget.group?.name {
                name += " (\(area))"
            }
            return AnalyticsCategory(id: id, name: name, amount: amount, colorHex: budget.iconColorHex)
        }
        .sorted { $0.amount > $1.amount }
    }
}

/// What round-up has collected: the differences between the rounded and the
/// original amounts of the bookings, not the balance of the reserve (payouts
/// and deletions would falsify that). Counted in the chosen area, or in all
/// areas when none is chosen, like the other figures.
struct RoundUpSavings: Equatable {
    /// The differences of the bookings in the chosen month.
    let month: Decimal
    /// The differences of all months.
    let total: Decimal
    /// Whether any booking in the area was ever rounded; the tile is hidden
    /// otherwise.
    let hasRoundedUp: Bool

    init(transactions: [Transaction], month date: Date, group: BudgetGroup?) {
        var month = Decimal.zero
        var total = Decimal.zero
        var any = false
        for transaction in transactions {
            guard group == nil || transaction.effectiveGroup === group,
                  let original = transaction.roundUpOriginalAmount else { continue }
            let difference = transaction.amount - original
            guard difference > 0 else { continue }
            any = true
            total += difference
            if transaction.date.isInSameMonth(as: date) { month += difference }
        }
        self.month = month
        self.total = total
        hasRoundedUp = any
    }
}
