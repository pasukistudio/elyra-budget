import Charts
import SwiftData
import SwiftUI

// Karten unter dem Budgetstatus.
extension OverviewView {
    // MARK: - Fixkosten

    /// Open manual bookings up to today, the same as under "Fällig" in the
    /// fixed costs.
    private var dueFixedCosts: [FixedCostDueItem] {
        guard selectedDate.isInSameMonth(as: .now) else { return [] }
        return FixedCostScheduler.pendingManualBookings(
            fixedCosts: fixedCosts.filter {
                AreaScope.contains($0.group, selected: selectedGroup, currencyCode: currencyCode)
            },
            transactions: transactions
        )
    }

    var fixedCostsCard: some View {
        let due = dueFixedCosts
        let calendar = Calendar.autoupdatingCurrent
        let today = calendar.startOfDay(for: .now)
        // In the running month, what is not due yet follows the due ones.
        let planned = selectedDate.isInSameMonth(as: .now)
            ? visibleFixedCosts.filter { calendar.startOfDay(for: $0.dueDate) > today }
            : visibleFixedCosts
        let rows = Array((due + planned).prefix(3))

        return DesignCard {
            VStack(alignment: .leading, spacing: 8) {
                headerButton(.fixedCosts, identifier: "overview-fixed-costs") {
                    CardHeader(
                        title: due.isEmpty ? Text("Nächste Fixkosten") : Text("Fällige Fixkosten"),
                        symbol: "calendar.badge.clock",
                        color: DesignColor.fixedCost,
                        detail: due.isEmpty ? nil : Text("\(due.count) offen"),
                        showsChevron: true
                    )
                }
                if rows.isEmpty {
                    OverviewEmptyRow(text: "In diesem Monat sind keine Fixkosten geplant.")
                } else {
                    ForEach(rows) { item in
                        fixedCostRow(item, isDue: due.contains { $0.id == item.id })
                    }
                }
            }
        }
    }

    func fixedCostRow(_ item: FixedCostDueItem, isDue: Bool) -> some View {
        let amount = item.amount.formatted(.currency(code: currencyCode))
        let date = item.dueDate.formatted(.dateTime.day().month(.abbreviated))
        let detail: String = if !isDue {
            "\(amount) · \(String(localized: "am \(date)"))"
        } else if Calendar.autoupdatingCurrent.isDateInToday(item.dueDate) {
            "\(amount) · \(String(localized: "heute fällig"))"
        } else {
            String(localized: "\(amount) · überfällig")
        }

        return AdaptiveStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.fixedCost.title)
                    .font(.body.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(isDue ? DesignColor.warn.readable : Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if isDue {
                Button("Am \(date) buchen") { book(item) }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    // One line beside the name; it may wrap with large type.
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                    .accessibilityLabel(String(localized: "\(item.fixedCost.title) am \(date) buchen"))
            }
        }
        .padding(.vertical, 4)
    }

    /// A card head that leads to the full list.
    private func headerButton(
        _ target: OverviewTarget,
        identifier: String,
        @ViewBuilder header: () -> CardHeader
    ) -> some View {
        Button {
            open(target)
        } label: {
            header()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    func book(_ item: FixedCostDueItem) {
        let repository = SwiftDataFixedCostRepository(modelContext: modelContext)
        do {
            if let id = try repository.book(item, savingsGoals: savingsGoals) {
                bookingUndo?.offer([(id, item)])
            }
        } catch {
            bookingProblem = error.localizedDescription
            return
        }
        // The reminders follow what is still open.
        let allFixedCosts = (try? repository.allFixedCosts()) ?? fixedCosts
        let allTransactions = (try? repository.allTransactions()) ?? transactions
        Task {
            await FixedCostNotificationScheduler.reschedule(
                fixedCosts: allFixedCosts,
                transactions: allTransactions
            )
        }
    }

    // MARK: - Budgets

    func budgetsCard(usage: [UUID: Decimal]) -> some View {
        DesignCard {
            VStack(alignment: .leading, spacing: 14) {
                headerButton(.budgets, identifier: "overview-budgets") {
                    CardHeader(
                        title: Text("Budgets"),
                        symbol: "chart.pie.fill",
                        color: areaColor,
                        detail: visibleBudgets.isEmpty ? nil : Text("Alle \(visibleBudgets.count)"),
                        showsChevron: true
                    )
                }
                if visibleBudgets.isEmpty {
                    switch BudgetMonthHint.of(
                        budgets.filter { AreaScope.contains($0.group, selected: selectedGroup, currencyCode: currencyCode) },
                        in: selectedDate
                    ) {
                    case .noBudgets:
                        OverviewEmptyRow(text: "Noch keine Budgets angelegt.")
                    case .startsLater(let start):
                        OverviewEmptyRow(text: "Deine Budgets gelten ab \(BudgetMonthHint.monthName(start)).")
                    case .noneThisMonth:
                        OverviewEmptyRow(text: "Keine Budgets in diesem Monat")
                    }
                } else {
                    ForEach(overviewBudgets(usage), id: \.persistentModelID) { budget in
                        NavigationLink {
                            BudgetDetailView(budget: budget, selectedDate: selectedDate)
                        } label: {
                            budgetRow(budget, spent: usage[budget.id] ?? 0)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func budgetRow(_ budget: Budget, spent: Decimal) -> some View {
        let status = MonthlyBudgetStatus.of(budget, spent: spent, month: selectedDate, settings: profiles.first)
        let limit = budget.limit(in: selectedDate)
        let remaining = limit - spent
        let text: String = if status == .noLimit {
            String(localized: "\(spent.formatted(.currency(code: currencyCode))) ausgegeben")
        } else if remaining < 0 {
            String(localized: "\(abs(remaining).formatted(.currency(code: currencyCode))) drüber")
        } else {
            String(localized: "\(remaining.formatted(.currency(code: currencyCode))) frei")
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                IconTile(symbol: budget.iconName, color: Color(hexString: budget.iconColorHex), size: 34)
                AdaptiveStack(spacing: 2) {
                    Text(budget.name)
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(text)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(status.rowTextColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .layoutPriority(1)
                }
            }
            if status != .noLimit {
                ProgressBar(progress: spent.progress(of: limit), color: status.color)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Ausgabenverteilung

    func distributionCard(usage: [UUID: Decimal]) -> some View {
        // Chart and list show the same entries.
        let slices = OverviewBudgetSpending.limited(
            budgetSpendings(usage), to: 4
        )

        return DesignCard {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(title: Text("Ausgabenverteilung"), symbol: "chart.pie.fill", color: accentColor)
                if slices.isEmpty {
                    OverviewEmptyRow(text: "In diesem Monat gibt es noch keine Budgetausgaben.")
                } else {
                    SpendingDonut(slices: slices, currencyCode: currencyCode)
                }
            }
        }
    }

    // MARK: - Letzte Buchungen

    func recentCard(_ monthTransactions: [Transaction]) -> some View {
        DesignCard {
            VStack(alignment: .leading, spacing: 10) {
                headerButton(.transactions, identifier: "overview-transactions") {
                    CardHeader(
                        title: Text("Letzte Buchungen"),
                        symbol: "list.bullet",
                        color: areaColor,
                        detail: Text("Alle"),
                        showsChevron: true
                    )
                }
                if monthTransactions.isEmpty {
                    OverviewEmptyRow(text: "In diesem Monat gibt es keine Buchungen.")
                } else {
                    ForEach(Array(monthTransactions.prefix(4)), id: \.persistentModelID) { transaction in
                        Button {
                            editingTransaction = transaction
                        } label: {
                            recentRow(transaction)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Öffnet die Buchung")
                    }
                }
            }
        }
    }

    func recentRow(_ transaction: Transaction) -> some View {
        // Expenses stay neutral; red belongs to the budget status.
        let amountColor: Color = switch transaction.type {
        case .expense: .primary
        case .income: DesignColor.income
        case .refund: DesignColor.refund
        }
        let date = transaction.localDate().formatted(.dateTime.day().month(.abbreviated))

        return MoneyRow(
            symbol: transaction.budget?.iconName ?? transaction.type.systemImage,
            color: transaction.budget.map { Color(hexString: $0.iconColorHex) }
                ?? (transaction.type == .expense ? .gray : amountColor),
            title: Text(transaction.title),
            subtitle: Text(verbatim: transaction.budget.map { "\($0.name) · \(date)" } ?? date),
            amount: money(transaction.signedAmount),
            amountColor: amountColor
        )
    }

    // MARK: - Sparen

    var savingsCard: some View {
        let goals = visibleSavingsGoals

        return DesignCard {
            VStack(alignment: .leading, spacing: 12) {
                headerButton(.savings, identifier: "overview-savings") {
                    CardHeader(
                        title: Text("Sparen"),
                        symbol: "banknote.fill",
                        color: DesignColor.saving,
                        detail: goals.isEmpty ? nil : money(SavingsFigures.saved(goals)),
                        showsChevron: true
                    )
                }
                if goals.isEmpty {
                    OverviewEmptyRow(text: "Noch keine Sparziele oder Rücklagen angelegt.")
                } else {
                    ForEach(overviewSavingsGoals, id: \.persistentModelID) { goal in
                        VStack(alignment: .leading, spacing: 6) {
                            AdaptiveStack(spacing: 2) {
                                Text(goal.name)
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(goal.visualProgress, format: .percent.precision(.fractionLength(0)))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            ProgressBar(progress: goal.visualProgress, color: DesignColor.saving)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    // MARK: - Statistik

    var statisticsCard: some View {
        Button {
            if proAccess.hasPro {
                showingAnalytics = true
            } else {
                showingProUpgrade = true
            }
        } label: {
            DesignCard {
                VStack(alignment: .leading, spacing: 12) {
                    CardHeader(
                        title: Text("Statistik"),
                        symbol: "chart.xyaxis.line",
                        color: accentColor,
                        detail: proAccess.hasPro ? nil : Text("PRO"),
                        showsChevron: true
                    )
                    Text("Verlauf, Ausgaben nach Budget und Monatsbericht als PDF.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                    // Figures are part of Pro, also the small ones.
                    if proAccess.hasPro {
                        let months = AnalyticsMonth.history(
                            transactions: visibleTransactions,
                            endingAt: selectedDate
                        )
                        // Without any spending the chart is an empty area.
                        if AnalyticsMonth.hasSpending(months) {
                            SpendingHistoryChart(months: months, selected: selectedDate, accent: accentColor)
                                .frame(height: 90)
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("overview-statistics")
    }
}
