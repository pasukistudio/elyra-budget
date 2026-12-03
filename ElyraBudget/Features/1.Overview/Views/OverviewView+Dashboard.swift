import Charts
import SwiftData
import SwiftUI

// Dashboard-Karten und Snapshots.
extension OverviewView {
    var dashboardCard: some View {
        VStack(spacing: 8) {
            TabView(selection: $dashboardPage) {
                budgetSummaryPage
                    .tag(0)
                spendingDistributionPage
                    .tag(1)
            }
            #if os(iOS)
            .tabViewStyle(.page(indexDisplayMode: .never))
            #else
            .tabViewStyle(.automatic)
            #endif
            .frame(height: 260)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: dashboardCardCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: dashboardCardCornerRadius, style: .continuous)
                    .stroke(.primary.opacity(0.07), lineWidth: 1)
            }

            HStack(spacing: 6) {
                ForEach(0 ..< 2, id: \.self) { page in
                    Capsule(style: .continuous)
                        .fill(page == dashboardPage ? statusColor : Color.secondary.opacity(0.25))
                        .frame(width: page == dashboardPage ? 18 : 6, height: 6)
                        .animation(.easeInOut(duration: 0.2), value: dashboardPage)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Dashboard-Seite \(dashboardPage + 1) von 2")
        }
    }

    var budgetSummaryPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Budgetstatus", systemImage: "chart.bar.fill")
                    .font(.headline)
                Spacer()
                Button {
                    showingSelectedGroupEditor = true
                } label: {
                    Label(
                        monthlyLimit > 0 ? "Anpassen" : "Festlegen",
                        systemImage: "pencil"
                    )
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(
                    monthlyLimit > 0
                        ? "Monatsbudget anpassen"
                        : "Monatsbudget festlegen"
                )
            }

            Text(selectedGroup?.name ?? "Bereich auswählen")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(statusTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(statusColor)
                    Text(monthlyLimit > 0 ? monthlyAvailable : monthlyUsed, format: .currency(code: currencyCode))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                    Text(monthlyLimit > 0 ? "verfügbar in diesem Monat" : "ausgegeben in diesem Monat")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Gauge(value: monthlyProgress, in: 0 ... 1) {
                    EmptyView()
                } currentValueLabel: {
                    Text("\(Int(monthlyProgress * 100)) %")
                        .font(.caption.weight(.bold))
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(statusColor)
                .frame(width: 78, height: 78)
            }

            if monthlyLimit <= 0 {
                Text("Für diesen Bereich ist noch kein Monatsbudget festgelegt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Filled as far as the budget is used, like the ring above.
            ProgressView(value: monthlyProgress)
                .tint(statusColor)
                .accessibilityLabel("Verwendeter Anteil des Monatsbudgets")

            HStack(spacing: 0) {
                DashboardMetric(title: "Gesamt", value: monthlyLimit, currencyCode: currencyCode)
                Spacer()
                DashboardMetric(title: "Verwendet", value: monthlyUsed, currencyCode: currencyCode)
            }
        }
        .padding(20)
    }

    var spendingDistributionPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Ausgabenverteilung", systemImage: "chart.pie.fill")
                .font(.headline)

            if budgetSpendings.isEmpty {
                OverviewEmptyRow(text: "In diesem Monat gibt es noch keine Budgetausgaben.")
                    .frame(maxHeight: .infinity, alignment: .center)
            } else {
                HStack(spacing: 18) {
                    Chart(spendingSlices) { spending in
                        SectorMark(
                            angle: .value("Ausgaben", NSDecimalNumber(decimal: spending.amount).doubleValue),
                            innerRadius: .ratio(0.58),
                            angularInset: 2
                        )
                        .foregroundStyle(spending.color)
                    }
                    .chartLegend(.hidden)
                    .frame(width: 128, height: 128)

                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(spendingSlices) { spending in
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(spending.color)
                                    .frame(width: 8, height: 8)
                                Text(spending.name)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(spending.amount, format: .currency(code: currencyCode))
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(20)
    }

    var cardBackground: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    var dashboardCardCornerRadius: CGFloat {
        #if os(macOS)
        return 16
        #else
        return 24
        #endif
    }

    var overviewContentMaxWidth: CGFloat? {
        #if os(macOS)
        return 1_180
        #else
        return nil
        #endif
    }

    var overviewHorizontalPadding: CGFloat {
        #if os(macOS)
        return 28
        #else
        return 16
        #endif
    }

    var overviewVerticalPadding: CGFloat {
        #if os(macOS)
        return 24
        #else
        return 16
        #endif
    }

    var todayTransactionsCard: some View {
        OverviewCard(title: "Buchungen", systemImage: "calendar") {
            if todayTransactions.isEmpty {
                OverviewEmptyRow(text: "In diesem Monat gibt es keine Buchungen.")
            } else {
                ForEach(Array(todayTransactions.prefix(4)), id: \.persistentModelID) { transaction in
                    Button {
                        editingTransaction = transaction
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: transaction.type.systemImage)
                                .foregroundStyle(transaction.type == .expense ? Color.red : Color.green)
                                .frame(width: 24)
                            Text(transaction.title)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer()
                            Text(transaction.signedAmount, format: .currency(code: currencyCode))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(transaction.type == .expense ? Color.red : Color.green)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Öffnet die Buchung")
                }
            }
        }
    }

    var budgetSnapshot: some View {
        OverviewCard(title: "Budgets", systemImage: "chart.bar.fill") {
            if visibleBudgets.isEmpty {
                OverviewEmptyRow(text: "Noch keine Budgets angelegt.")
            } else {
                ForEach(overviewBudgets, id: \.persistentModelID) { budget in
                    OverviewBudgetRow(
                        budget: budget,
                        transactions: visibleTransactions,
                        month: currentMonth,
                        currencyCode: currencyCode
                    )
                }
            }
        }
    }

    var fixedCostsSnapshot: some View {
        OverviewCard(title: "Nächste Fixkosten", systemImage: "calendar.badge.clock") {
            if visibleFixedCosts.isEmpty {
                OverviewEmptyRow(text: "In diesem Monat sind keine Fixkosten geplant.")
            } else {
                ForEach(Array(visibleFixedCosts.prefix(3))) { item in
                    HStack(spacing: 12) {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(.secondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.fixedCost.title).font(.subheadline.weight(.semibold))
                            Text(item.dueDate, format: .dateTime.day().month(.abbreviated))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(item.fixedCost.amount, format: .currency(code: currencyCode))
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
    }

    var savingsSnapshot: some View {
        OverviewCard(title: "Sparen", systemImage: "banknote.fill") {
            if visibleSavingsGoals.isEmpty {
                OverviewEmptyRow(text: "Noch keine Sparziele oder Rücklagen angelegt.")
            } else {
                HStack {
                    Text("Gespart")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(totalSaved, format: .currency(code: currencyCode))
                        .font(.subheadline.weight(.semibold))
                }

                ForEach(overviewSavingsGoals, id: \.persistentModelID) { goal in
                    HStack(spacing: 12) {
                        IconBadgeView(
                            iconName: goal.iconName,
                            color: Color(hexString: goal.iconColorHex),
                            size: 32
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(goal.name).font(.subheadline.weight(.semibold))
                            if let target = goal.targetAmount, target > 0 {
                                Text("von \(target, format: .currency(code: currencyCode))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Freie Rücklage")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if goal.targetAmount != nil {
                            ProgressRingView(
                                progress: goal.visualProgress,
                                color: Color(hexString: goal.iconColorHex)
                            )
                        } else {
                            Text(goal.savedAmount(asOf: monthInterval.end.addingTimeInterval(-1)), format: .currency(code: currencyCode))
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }
        }
    }
}
