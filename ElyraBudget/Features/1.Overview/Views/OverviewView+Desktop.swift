import Charts
import SwiftData
import SwiftUI

// macOS-Dashboard: Panels, Trendkarte, Erkenntnisse und Budgettabelle.
extension OverviewView {
    #if os(macOS)
    var macDesktopDashboard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 18) {
                macDashboardPanel {
                    budgetSummaryPage
                }
                macDashboardPanel {
                    spendingDistributionPage
                }
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ],
                spacing: 14
            ) {
                DashboardMetricTile(
                    title: "Ausgaben",
                    value: monthlyUsed,
                    currencyCode: currencyCode,
                    systemImage: "arrow.up.right",
                    tint: .red
                )
                DashboardMetricTile(
                    title: "Verfügbar",
                    value: monthlyLimit > 0 ? monthlyAvailable : 0,
                    currencyCode: currencyCode,
                    systemImage: "checkmark.circle",
                    tint: statusColor
                )
                DashboardMetricTile(
                    title: "Buchungen",
                    value: Decimal(todayTransactions.count),
                    suffix: " im Monat",
                    systemImage: "list.bullet.rectangle",
                    tint: .blue
                )
                DashboardMetricTile(
                    title: "Gespart",
                    value: totalSaved,
                    currencyCode: currencyCode,
                    systemImage: "banknote",
                    tint: .green
                )
            }

            HStack(alignment: .top, spacing: 18) {
                monthlyTrendCard
                    .layoutPriority(1)
                budgetTableCard
                    .frame(width: 410)
            }

            financialInsightsCard

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 18),
                    GridItem(.flexible(), spacing: 18)
                ],
                spacing: 18
            ) {
                todayTransactionsCard
                fixedCostsSnapshot
                savingsSnapshot
            }
        }
    }

    func macDashboardPanel<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: dashboardCardCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: dashboardCardCornerRadius, style: .continuous)
                    .stroke(.primary.opacity(0.07), lineWidth: 1)
            }
    }
    #endif

    #if os(macOS)

    var monthlyTrendCard: some View {
        OverviewCard(title: "Monatsverlauf", systemImage: "chart.xyaxis.line") {
            Text("Einnahmen und Ausgaben der letzten sechs Monate")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                chartLegendItem(title: "Ausgaben", color: .red)
                chartLegendItem(title: "Einnahmen", color: .green)
                Spacer()
            }

            Chart(monthlyTrend) { point in
                BarMark(
                    x: .value("Monat", point.month, unit: .month),
                    y: .value("Betrag", point.expenses)
                )
                .foregroundStyle(.red.gradient)
                .position(by: .value("Kategorie", "Ausgaben"))

                BarMark(
                    x: .value("Monat", point.month, unit: .month),
                    y: .value("Betrag", point.income)
                )
                .foregroundStyle(.green.gradient)
                .position(by: .value("Kategorie", "Einnahmen"))
            }
            .chartLegend(.hidden)
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(.secondary.opacity(0.35))
                    AxisTick()
                    AxisValueLabel(format: .dateTime.month(.abbreviated))
                }
            }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(amount, format: .currency(code: currencyCode).precision(.fractionLength(0)))
                        }
                    }
                }
            }
            .frame(height: 280)
        }
        .frame(maxWidth: .infinity)
    }

    func chartLegendItem(title: LocalizedStringKey, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    var financialInsightsCard: some View {
        OverviewCard(title: "Finanzielle Einblicke", systemImage: "lightbulb.fill") {
            HStack(alignment: .top, spacing: 0) {
                FinancialInsight(
                    title: "Ø pro Tag",
                    value: monthlyDailyAverage.formatted(.currency(code: currencyCode)),
                    detail: "bei \(elapsedMonthDays) Tagen",
                    systemImage: "calendar",
                    tint: .orange
                )
                Divider().frame(height: 54)
                FinancialInsight(
                    title: "Größte Ausgabe",
                    value: largestExpense?.amount.formatted(.currency(code: currencyCode)) ?? "–",
                    detail: largestExpense?.title ?? "Noch keine Ausgabe",
                    systemImage: "arrow.up.right",
                    tint: .red
                )
                Divider().frame(height: 54)
                FinancialInsight(
                    title: "Offene Fixkosten",
                    value: pendingFixedCostTotal.formatted(.currency(code: currencyCode)),
                    detail: "\(visibleFixedCosts.count) anstehend",
                    systemImage: "calendar.badge.clock",
                    tint: .purple
                )
                Divider().frame(height: 54)
                FinancialInsight(
                    title: "Stärkstes Budget",
                    value: strongestBudget?.name ?? "–",
                    detail: strongestBudget.map { budgetUsage(for: $0).formatted(.currency(code: currencyCode)) } ?? "Noch keine Ausgaben",
                    systemImage: "chart.bar.fill",
                    tint: .blue
                )
            }
        }
    }

    var elapsedMonthDays: Int {
        let calendar = Calendar.autoupdatingCurrent
        let start = calendar.dateInterval(of: .month, for: currentMonth)?.start ?? currentMonth
        let end = min(Date.now, monthInterval.end.addingTimeInterval(-1))
        return max(1, (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)
    }

    var monthlyDailyAverage: Decimal {
        monthlyUsed / Decimal(elapsedMonthDays)
    }

    var largestExpense: Transaction? {
        monthlyExpenseTransactions.max { lhs, rhs in
            lhs.budgetImpact < rhs.budgetImpact
        }
    }

    var pendingFixedCostTotal: Decimal {
        visibleFixedCosts.reduce(.zero) { $0 + $1.fixedCost.amount }
    }

    var strongestBudget: Budget? {
        tableBudgets.first
    }

    var budgetTableCard: some View {
        OverviewCard(title: "Budgetübersicht", systemImage: "tablecells") {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("Budget").gridColumnAlignment(.leading)
                    Text("Verbrauch").gridColumnAlignment(.trailing)
                    Text("Status").gridColumnAlignment(.trailing)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

                Divider()

                ForEach(Array(tableBudgets.prefix(5)), id: \.persistentModelID) { budget in
                    let spent = budgetUsage(for: budget)
                    let remaining = budget.limit - spent
                    GridRow {
                        HStack(spacing: 8) {
                            BudgetIconView(budget: budget)
                            Text(budget.name)
                                .lineLimit(1)
                        }
                        .font(.subheadline.weight(.medium))

                        Text(spent, format: .currency(code: currencyCode))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Text(
                            budget.limit > 0
                                ? (remaining >= 0
                                    ? remaining.formatted(.currency(code: currencyCode))
                                    : "Über Limit")
                                : "Kein Limit"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(remaining >= 0 ? Color.secondary : Color.red)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
    }

    var tableBudgets: [Budget] {
        visibleBudgets.sorted { budgetUsage(for: $0) > budgetUsage(for: $1) }
    }

    var monthlyTrend: [OverviewMonthlyTrendPoint] {
        let calendar = Calendar.autoupdatingCurrent
        let currentStart = calendar.dateInterval(of: .month, for: currentMonth)?.start ?? currentMonth

        return (-5 ... 0).compactMap { offset in
            guard let month = calendar.date(byAdding: .month, value: offset, to: currentStart),
                  let interval = calendar.dateInterval(of: .month, for: month) else {
                return nil
            }

            let monthTransactions = visibleTransactions.filter {
                interval.contains($0.date)
            }
            let expenses = monthTransactions
                .filter { $0.type == .expense }
                .reduce(.zero) { result, transaction in
                    result + (transaction.budget?.budgetImpact(for: transaction)
                        ?? transaction.budgetImpact)
                }
            let income = monthTransactions
                .filter { $0.type == .income }
                .reduce(.zero) { $0 + abs($1.amount) }

            return OverviewMonthlyTrendPoint(
                month: month,
                expenses: NSDecimalNumber(decimal: expenses).doubleValue,
                income: NSDecimalNumber(decimal: income).doubleValue
            )
        }
    }
    #endif
}
