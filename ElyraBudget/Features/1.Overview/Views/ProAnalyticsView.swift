import Charts
import SwiftData
import SwiftUI

struct ProAnalyticsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ProAccessManager.self) private var proAccess
    @Environment(\.appCurrencyCode) private var currencyCode

    @Query(sort: [SortDescriptor<Transaction>(\.date)])
    private var transactions: [Transaction]

    @Query(sort: [SortDescriptor<BudgetGroup>(\.sortOrder)])
    private var groups: [BudgetGroup]

    let selectedDate: Date
    let selectedGroup: BudgetGroup?
    @State private var exportURL: URL?
    @State private var showingUpgrade = false
    @State private var errorMessage: String?

    private var visibleTransactions: [Transaction] {
        transactions.filter {
            $0.date.isInSameMonth(as: selectedDate)
                && (AreaScope.contains($0.effectiveGroup, selected: selectedGroup, currencyCode: currencyCode))
        }
    }

    private var summary: AnalyticsSummary {
        AnalyticsSummary(transactions: visibleTransactions)
    }

    private var roundedUp: RoundUpSavings {
        RoundUpSavings(transactions: transactions, month: selectedDate, group: selectedGroup)
    }

    var body: some View {
        NavigationStack {
            Group {
                if proAccess.hasPro {
                    analyticsContent
                } else {
                    ProTeaser(
                        title: "Dein Monat in Zahlen",
                        message: "Wohin dein Geld geht, was übrig bleibt und wie sich Budgets entwickeln.",
                        feature: String(localized: "Statistiken und Monatsberichte")
                    ) {
                        analyticsContent
                    }
                }
            }
            .navigationTitle("Statistiken")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
            .sheet(item: Binding(
                get: { exportURL.map(AnalyticsExportFile.init) },
                set: { exportURL = $0?.url }
            )) { file in
                NavigationStack {
                    ShareLink(item: file.url) {
                        Label("Bericht teilen", systemImage: "square.and.arrow.up")
                            .padding()
                    }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Fertig") { exportURL = nil }
                        }
                    }
                }
                .presentationDetents([.height(180)])
            }
            .alert("Bericht nicht möglich", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? String(localized: "Der Bericht konnte nicht erstellt werden."))
            }
        }
    }

    private var footnoteText: String {
        let base = String(localized: "Ausgaben wie in der Übersicht: nach Abzug von Rückerstattungen und Anteilen aus Sparzielen, Fixkosten nur, wo das Budget sie anrechnet.")
        guard roundedUp.hasRoundedUp else { return base }
        return base + " " + String(localized: "Aufgerundet: Summe der Rundungsdifferenzen deiner Buchungen, nicht der Stand der Rücklage.")
    }

    private var analyticsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(selectedDate, format: .dateTime.month(.wide).year())
                    .font(.title3.bold())

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    AnalyticsMetric(title: "Ausgaben", value: summary.spent, color: .red, currencyCode: currencyCode)
                    AnalyticsMetric(title: "Einnahmen", value: summary.income, color: .green, currencyCode: currencyCode)
                    AnalyticsMetric(title: "Rückerstattungen", value: summary.refunds, color: .teal, currencyCode: currencyCode)
                    AnalyticsMetric(title: "Buchungen", value: Decimal(visibleTransactions.count), color: .orange, currencyCode: nil)
                    if roundedUp.hasRoundedUp {
                        AnalyticsMetric(
                            title: "Aufgerundet",
                            value: roundedUp.month,
                            color: .mint,
                            currencyCode: currencyCode,
                            detail: String(
                                localized: "Seit Beginn: \(roundedUp.total.formatted(.currency(code: currencyCode)))"
                            )
                        )
                    }
                }

                Text(footnoteText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if !summary.categories.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Ausgaben nach Budget").font(.headline)
                        Chart(summary.categories) { category in
                            BarMark(x: .value("Betrag", NSDecimalNumber(decimal: category.amount).doubleValue), y: .value("Budget", category.name))
                                .foregroundStyle(.tint)
                        }
                        .frame(height: max(180, CGFloat(summary.categories.count * 58)))
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }

                Button(action: exportReport) {
                    Label("Monatsbericht als PDF teilen", systemImage: "doc.richtext")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
    }

    private func exportReport() {
        do {
            exportURL = try TransactionExportService.write(
                transactions: visibleTransactions,
                month: selectedDate,
                currencyCode: currencyCode,
                format: .pdf
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct AnalyticsCategory: Identifiable, Equatable {
    /// The budget, or `nil` for bookings without one.
    let id: UUID?
    let name: String
    let amount: Decimal
}

/// The figures of the statistics, counted the way the overview counts:
/// what a booking takes from its budget (`Budget.budgetImpact(for:)`), so
/// savings-goal shares, the fixed-cost switch and refunds agree.
struct AnalyticsSummary {
    let spent: Decimal
    let income: Decimal
    let refunds: Decimal
    let categories: [AnalyticsCategory]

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
            return AnalyticsCategory(id: id, name: name, amount: amount)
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

private struct AnalyticsMetric: View {
    let title: LocalizedStringKey
    let value: Decimal
    let color: Color
    let currencyCode: String?
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            if let currencyCode {
                Text(value, format: .currency(code: currencyCode)).font(.headline)
            } else {
                Text(NSDecimalNumber(decimal: value).intValue, format: .number)
                    .font(.headline)
            }
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct AnalyticsExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}
