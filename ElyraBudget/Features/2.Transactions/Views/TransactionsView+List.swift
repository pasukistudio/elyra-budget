import OSLog
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// Leere Ansicht, Buchungsliste, Gruppierung und Kontextmenü.
extension TransactionsView {
    // MARK: - Leere Ansicht

    @ViewBuilder
    var emptyState: some View {
        Group {
            // With a search or a filter, the month may well have bookings.
            if !normalizedSearchText.isEmpty || hasActiveFilters {
                ContentUnavailableView(
                    "Keine passenden Buchungen",
                    systemImage: "magnifyingglass",
                    description: Text("Ändere die Suche oder setze die Filter zurück.")
                )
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
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: .center
        )
    }

    // MARK: - Buchungsliste

    var transactionList: some View {
        List {
            ForEach(
            groupedTransactions,
                id: \.date
            ) { group in
                Section {
                    ForEach(group.transactions, id: \.persistentModelID) { transaction in
                        TransactionRowView(
                            transaction: transaction,
                            currencyCode: currencyCode
                        )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editingTransaction = transaction
                            }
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
                    TransactionDaySectionHeader(date: group.date)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        .frame(maxWidth: 1_120)
        .frame(maxWidth: .infinity)
        #endif
    }

    // MARK: - Gruppierung

    var groupedTransactions:
        [TransactionDayGroup] {
        let calendar = Calendar.current

        let grouped = Dictionary(
            grouping: displayedTransactions
        ) { transaction in
            calendar.startOfDay(
                for: transaction.date
            )
        }

        return grouped
            .map { date, transactions in
                TransactionDayGroup(
                    date: date,
                    transactions:
                        transactions.sorted {
                            if $0.date == $1.date {
                                if $0.createdAt == $1.createdAt {
                                    return $0.id.uuidString > $1.id.uuidString
                                }
                                return $0.createdAt > $1.createdAt
                            }

                            return $0.date > $1.date
                        }
                )
            }
            .sorted {
                $0.date > $1.date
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
    }
}
