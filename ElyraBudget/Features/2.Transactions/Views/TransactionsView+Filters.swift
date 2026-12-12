import SwiftUI

// Suchfeld, Filter-Chips und Tagesfilter.
extension TransactionsView {
    // MARK: - Suche

    var searchBar: some View {
        HStack {
            TextField("Buchungen suchen", text: $searchText, prompt: Text("Alle Monate durchsuchen"))
                .textFieldStyle(.roundedBorder)
                .focused($searchFieldFocused)
                .submitLabel(.search)
                .accessibilityLabel("Buchungen suchen")

            Button {
                showingSearch = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Suche schließen")
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .designContentWidth()
        // A bar material would reach up over the month strip and the title.
        .background(DesignColor.page, ignoresSafeAreaEdges: [])
    }

    // MARK: - Chips

    /// The day filter counts only without a search.
    var hasActiveFilters: Bool {
        (dayFilterEnabled && !listFilter.isSearching)
            || selectedBudgetFilter != .all
            || selectedTransactionType != nil
    }

    func resetFilters() {
        dayFilterEnabled = false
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
                if !showingSearch {
                    chipButton(action: { showingSearch = true }) {
                        FilterChip(
                            label: Text(Image(systemName: "magnifyingglass")),
                            isSelected: false,
                            accent: accentColor
                        )
                    }
                    .accessibilityLabel("Buchungen suchen")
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

                if !listFilter.isSearching {
                    dayChip
                }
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
        chipButton {
            draftDay = dayFilterEnabled ? selectedDay : selectedDate
            showingDayFilter = true
        } label: {
            FilterChip(
                label: dayFilterEnabled
                    ? Text(selectedDay, format: .dateTime.day().month(.abbreviated))
                    : Text("Tage"),
                symbol: "calendar",
                isSelected: dayFilterEnabled,
                accent: accentColor
            )
        }
        .accessibilityIdentifier("transactions-day-filter")
    }

    // MARK: - Tagesfilter

    var dayFilterSheet: some View {
        NavigationStack {
            Form {
                DatePicker(
                    "Tag auswählen",
                    selection: $draftDay,
                    in: selectedMonthDateRange,
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)

                Button("Alle Tage") {
                    dayFilterEnabled = false
                    showingDayFilter = false
                }
            }
            .navigationTitle("Tag auswählen")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheetToolbar(confirmTitle: "Fertig", onConfirm: {
                selectedDay = draftDay
                dayFilterEnabled = true
                showingDayFilter = false
            })
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
