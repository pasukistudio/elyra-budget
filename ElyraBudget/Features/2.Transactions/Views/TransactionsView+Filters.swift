import SwiftUI

// Filter-Chips und Tagesfilter.
extension TransactionsView {
    // MARK: - Chips

    /// The chosen day is the period shown, as the month is, not a filter.
    var hasActiveFilters: Bool {
        selectedBudgetFilter != .all || selectedTransactionType != nil
    }

    func resetFilters() {
        selectedBudgetFilter = .all
        selectedTransactionType = nil
    }

    /// Lines the first chip up with the cards, see `edgeToEdgeSection`.
    private var chipMargin: CGFloat {
        if #available(iOS 26.0, *) {
            16
        } else {
            0
        }
    }

    var filterChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                // In front: the only way to a single day.
                if !listFilter.isSearching {
                    dayChip
                }

                chipButton(action: resetFilters) {
                    FilterChip(label: Text("Alle"), isSelected: !hasActiveFilters, accent: accentColor)
                }

                ForEach(TransactionType.allCases) { type in
                    chipButton {
                        selectedTransactionType = selectedTransactionType == type ? nil : type
                    } label: {
                        FilterChip(
                            label: Text(type.title),
                            isSelected: selectedTransactionType == type,
                            accent: accentColor
                        )
                    }
                }

                budgetChip
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, chipMargin, for: .scrollContent)
    }

    private func chipButton<Label: View>(
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            label()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        // Without it, a tap anywhere in the list row would press every chip.
        .buttonStyle(.plain)
    }

    private var budgetChip: some View {
        Menu {
            Picker("Budget", selection: $selectedBudgetFilter) {
                Label("Alle Budgets", systemImage: "square.grid.2x2")
                    .tag(TransactionBudgetFilter.all)
                Label("Ohne Budget", systemImage: "tray")
                    .tag(TransactionBudgetFilter.withoutBudget)
                ForEach(availableBudgetFilters, id: \.id) { budget in
                    Label(budget.name, systemImage: budget.iconName)
                        .tag(TransactionBudgetFilter.budget(budget.id))
                }
            }
            .pickerStyle(.inline)
        } label: {
            FilterChip(
                label: budgetChipTitle,
                symbol: "chevron.down",
                isSelected: selectedBudgetFilter != .all,
                accent: accentColor
            )
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("transactions-budget-filter")
    }

    private var budgetChipTitle: Text {
        switch selectedBudgetFilter {
        case .all:
            Text("Budget")
        case .withoutBudget:
            Text("Ohne Budget")
        case .budget(let budgetID):
            Text(availableBudgetFilters.first { $0.id == budgetID }?.name ?? String(localized: "Budget"))
        }
    }

    private var dayChip: some View {
        chipButton(action: openCalendar) {
            FilterChip(
                label: selectedDay.map { Text($0, format: .dateTime.day().month(.abbreviated)) }
                    ?? Text("Tage"),
                symbol: "calendar",
                isSelected: selectedDay != nil,
                accent: accentColor
            )
        }
        .accessibilityIdentifier("transactions-day-filter")
    }
}
