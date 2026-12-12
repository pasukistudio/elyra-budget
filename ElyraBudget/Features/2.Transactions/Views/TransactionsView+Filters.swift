import SwiftUI

// Tages- und Budgetfilter inklusive Filterblatt.
extension TransactionsView {
    var dayFilterBar: some View {
        HStack {
            if showingSearch {
                TextField("Buchungen suchen", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFieldFocused)
                    .submitLabel(.search)

                Button {
                    searchText = ""
                    showingSearch = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suche schließen")
            } else {
                Button {
                    if !dayFilterEnabled {
                        selectedDay = selectedDate
                    }
                    showingFilters = true
                } label: {
                    Label(
                        "Filtern",
                        systemImage: hasActiveFilters
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle"
                    )
                }
                .buttonStyle(.bordered)

                Spacer(minLength: 12)

                Button {
                    showingSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.medium))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Buchungen suchen")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        // A bar material would reach up over the month strip and the title.
        .background(DesignColor.page, ignoresSafeAreaEdges: [])
    }

    var hasActiveFilters: Bool {
        dayFilterEnabled
            || selectedBudgetFilter != .all
            || selectedTransactionType != nil
    }

    var filterSheet: some View {
        NavigationStack {
            List {
                Section("Tage") {
                    Button {
                        dayFilterEnabled = false
                    } label: {
                        filterRow(
                            title: String(localized: "Alle Tage"),
                            systemImage: "calendar",
                            isSelected: !dayFilterEnabled
                        )
                    }

                    DatePicker(
                        "Tag auswählen",
                        selection: $selectedDay,
                        in: selectedMonthDateRange,
                        displayedComponents: [.date]
                    )
                    // The picker also writes back the same day with another
                    // time; that is not a choice.
                    .onChange(of: selectedDay) { oldDay, newDay in
                        if !Calendar.autoupdatingCurrent.isDate(oldDay, inSameDayAs: newDay) {
                            dayFilterEnabled = true
                        }
                    }
                }

                Section("Budget") {
                    Button {
                        selectedBudgetFilter = .all
                    } label: {
                        filterRow(
                            title: String(localized: "Alle Budgets"),
                            systemImage: "square.grid.2x2",
                            isSelected: selectedBudgetFilter == .all
                        )
                    }

                    Button {
                        selectedBudgetFilter = .withoutBudget
                    } label: {
                        filterRow(
                            title: String(localized: "Ohne Budget"),
                            systemImage: "tray",
                            isSelected: selectedBudgetFilter == .withoutBudget
                        )
                    }

                    ForEach(availableBudgetFilters, id: \.id) { budget in
                        Button {
                            selectedBudgetFilter = .budget(budget.id)
                        } label: {
                            filterRow(
                                title: budget.name,
                                systemImage: budget.iconName,
                                isSelected: selectedBudgetFilter == .budget(budget.id)
                            )
                        }
                    }
                }

                Section("Buchungsart") {
                    Button {
                        selectedTransactionType = nil
                    } label: {
                        filterRow(
                            title: String(localized: "Alle Arten"),
                            systemImage: "arrow.up.arrow.down",
                            isSelected: selectedTransactionType == nil
                        )
                    }

                    ForEach(TransactionType.allCases) { type in
                        Button {
                            selectedTransactionType = type
                        } label: {
                            filterRow(
                                title: type.title,
                                systemImage: type.systemImage,
                                isSelected: selectedTransactionType == type
                            )
                        }
                    }
                }

                if hasActiveFilters {
                    Section {
                        Button("Filter zurücksetzen", role: .destructive) {
                            dayFilterEnabled = false
                            selectedBudgetFilter = .all
                            selectedTransactionType = nil
                        }
                    }
                }
            }
            .navigationTitle("Filter")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        showingFilters = false
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    func filterRow(
        title: String,
        systemImage: String,
        isSelected: Bool
    ) -> some View {
        HStack(spacing: 12) {
            Label(title, systemImage: systemImage)
            Spacer(minLength: 12)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .foregroundStyle(isSelected ? Color.accentColor : .primary)
    }
}
