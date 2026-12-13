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
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(
                    title: due.isEmpty ? Text("Nächste Fixkosten") : Text("Fällige Fixkosten"),
                    symbol: "calendar.badge.clock",
                    color: DesignColor.fixedCost,
                    detail: due.isEmpty ? nil : Text("\(due.count) offen")
                )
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
                    .accessibilityLabel(String(localized: "\(item.fixedCost.title) am \(date) buchen"))
            }
        }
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

    func budgetsCard(_ monthTransactions: [Transaction]) -> some View {
        let usage = budgetUsage(monthTransactions)

        return DesignCard {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(title: Text("Budgets"), symbol: "chart.bar.fill", color: DesignColor.ok)
                if visibleBudgets.isEmpty {
                    OverviewEmptyRow(text: "Noch keine Budgets angelegt.")
                } else {
                    ForEach(overviewBudgets(usage), id: \.persistentModelID) { budget in
                        budgetRow(budget, spent: usage[budget.id] ?? 0)
                    }
                }
            }
        }
    }

    private func budgetRow(_ budget: Budget, spent: Decimal) -> some View {
        let status = MonthlyBudgetStatus.of(budget, spent: spent, settings: profiles.first)
        let remaining = budget.limit - spent
        let text: String = if status == .noLimit {
            String(localized: "Kein Limit")
        } else if remaining < 0 {
            String(localized: "\(abs(remaining).formatted(.currency(code: currencyCode))) drüber")
        } else {
            "\(remaining.formatted(.currency(code: currencyCode))) \(String(localized: "noch frei"))"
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
                        .foregroundStyle(status == .noLimit ? Color.secondary : status.color.readable)
                }
            }
            if status != .noLimit {
                ProgressBar(progress: spent.progress(of: budget.limit), color: status.color)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Ausgabenverteilung

    func distributionCard(_ monthTransactions: [Transaction]) -> some View {
        // Chart and list show the same entries.
        let slices = OverviewBudgetSpending.limited(
            budgetSpendings(budgetUsage(monthTransactions)), to: 4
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
                CardHeader(title: Text("Letzte Buchungen"), symbol: "list.bullet", color: accentColor)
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
        let date = transaction.date.formatted(.dateTime.day().month(.abbreviated))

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
        let asOf = monthInterval.end.addingTimeInterval(-1)

        return DesignCard {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(
                    title: Text("Sparen"),
                    symbol: "banknote.fill",
                    color: DesignColor.saving,
                    detail: visibleSavingsGoals.isEmpty ? nil : money(totalSaved)
                )
                if visibleSavingsGoals.isEmpty {
                    OverviewEmptyRow(text: "Noch keine Sparziele oder Rücklagen angelegt.")
                } else {
                    ForEach(overviewSavingsGoals, id: \.persistentModelID) { goal in
                        VStack(alignment: .leading, spacing: 6) {
                            AdaptiveStack(spacing: 2) {
                                Text(goal.name)
                                    .font(.body.weight(.medium))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Group {
                                    if goal.targetAmount != nil {
                                        Text(goal.visualProgress, format: .percent.precision(.fractionLength(0)))
                                    } else {
                                        money(goal.savedAmount(asOf: asOf))
                                    }
                                }
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                            if let target = goal.targetAmount {
                                ProgressBar(progress: goal.visualProgress, color: DesignColor.saving)
                                if target > 0 {
                                    Text("von \(target, format: .currency(code: currencyCode))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Text("Freie Rücklage")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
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
                        SpendingHistoryChart(
                            months: AnalyticsMonth.history(
                                transactions: visibleTransactions,
                                endingAt: selectedDate
                            ),
                            selected: selectedDate,
                            accent: accentColor
                        )
                        .frame(height: 90)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("overview-statistics")
    }
}
