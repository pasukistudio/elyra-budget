import SwiftData
import SwiftUI

// Buchungsliste, leere Ansicht und Kontextmenü.
extension TransactionsView {
    // MARK: - Buchungsliste

    /// Head, chips and empty state are rows of the list, so that everything scrolls
    /// under the large title together.
    var transactionList: some View {
        let filter = listFilter
        let shown = filter.apply(to: areaTransactions)

        // The chosen day, unless a search looks through all months.
        let day = filter.isSearching ? nil : selectedDay
        let dayHasBookings = day != nil && !TransactionListFilter(month: selectedDate, day: day)
            .apply(to: areaTransactions)
            .isEmpty

        return List {
            // A search spans all months, so no month or day to choose.
            if !filter.isSearching {
                RootHeaderSection()
            }

            if filter.isSearching {
                Section {
                    SectionTitle(title: Text("Treffer in allen Monaten"), trailing: Text(shown.count, format: .number))
                        .plainListRow()
                }
            }

            Section {
                filterChips
                    .plainListRow()
            }
            .edgeToEdgeSection()

            if shown.isEmpty {
                Section {
                    emptyState(searching: filter.isSearching)
                        .plainListRow()
                }
            }

            ForEach(TransactionDayGroup.groups(of: shown), id: \.date) { group in
                Section {
                    ForEach(group.transactions, id: \.persistentModelID) { transaction in
                        Button {
                            editingTransaction = transaction
                        } label: {
                            TransactionRowView(
                                transaction: transaction,
                                currencyCode: currencyCode
                            )
                            .contentShape(Rectangle())
                        }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Buchung bearbeiten")
                            .contextMenu {
                                transactionContextMenu(
                                    transaction
                                )
                            }
                            .swipeActions(
                                edge: .trailing,
                                allowsFullSwipe: false
                            ) {
                                deleteButton(transaction)
                                editButton(transaction)
                            }
                    }
                } header: {
                    TransactionDaySectionHeader(
                        date: group.date,
                        total: group.total,
                        currencyCode: currencyCode,
                        count: day == nil ? nil : group.transactions.count
                    )
                }
            }

            if let day, dayHasBookings {
                Section {
                    addOnDayButton(day)
                        .plainListRow()
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(8)
        .scrollDismissesKeyboard(.immediately)
        .designContentWidth()
    }

    private func addOnDayButton(_ day: Date) -> some View {
        Button(action: onNewTransaction) {
            Label(
                "Buchung am \(day.formatted(.dateTime.day().month(.abbreviated)))",
                systemImage: "plus"
            )
            .frame(maxWidth: .infinity)
        }
        .designButtonStyle()
        .controlSize(.large)
        .accessibilityIdentifier("transactions-add-on-day")
    }

    // MARK: - Leere Ansicht

    @ViewBuilder
    func emptyState(searching: Bool) -> some View {
        // With a search or a filter, the month may well have bookings.
        if let selectedDay, !searching, !hasActiveFilters {
            ContentUnavailableView {
                Label("Nichts gebucht", systemImage: "calendar")
            } description: {
                Text("Am \(selectedDay.formatted(.dateTime.day().month(.wide))) gibt es noch keine Buchung.")
            } actions: {
                Button(action: onNewTransaction) {
                    Label("Buchung hinzufügen", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                }
                .designButtonStyle(prominent: true)
                .controlSize(.large)
                // Otherwise the list row stretches it into a tall column.
                .fixedSize()
            }
        } else if searching || hasActiveFilters {
            ContentUnavailableView {
                Label("Keine passenden Buchungen", systemImage: "magnifyingglass")
            } description: {
                Text("Ändere die Suche oder setze die Filter zurück.")
            } actions: {
                if hasActiveFilters {
                    Button("Filter zurücksetzen", action: resetFilters)
                        .designButtonStyle()
                }
            }
        } else {
            ContentUnavailableView(
                "Noch keine Buchungen",
                systemImage: "list.bullet.rectangle",
                description: Text(
                    "Deine Einnahmen und Ausgaben erscheinen hier."
                )
            )
        }
    }

    // MARK: - Kontextmenü

    @ViewBuilder
    func transactionContextMenu(
        _ transaction: Transaction
    ) -> some View {
        editButton(transaction)

        Divider()

        deleteButton(transaction)
    }

    func editButton(
        _ transaction: Transaction
    ) -> some View {
        Button {
            editingTransaction = transaction
        } label: {
            Label(
                "Bearbeiten",
                systemImage: "pencil"
            )
        }
        .tint(.blue)
    }

    func deleteButton(
        _ transaction: Transaction
    ) -> some View {
        Button(
            role: .destructive
        ) {
            transactionToDelete = transaction
        } label: {
            Label(
                "Löschen",
                systemImage: "trash"
            )
        }
        // The app's accent would otherwise colour it too.
        .tint(.red)
    }
}

private extension View {
    /// A row that sits on the page instead of on a card.
    func plainListRow() -> some View {
        listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// Lets the chips run to the edge of the screen. Before iOS 26 a list
    /// cannot change the margins of one section, so they end at the cards.
    @ViewBuilder
    func edgeToEdgeSection() -> some View {
        if #available(iOS 26.0, *) {
            listSectionMargins(.horizontal, 0)
        } else {
            self
        }
    }
}
