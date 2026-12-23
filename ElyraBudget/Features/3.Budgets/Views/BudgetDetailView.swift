import SwiftData
import OSLog
import SwiftUI

struct BudgetDetailView: View {
    let budget: Budget
    @Environment(\.appCurrencyCode) private var currencyCode

    @Environment(\.modelContext)
    private var modelContext

    @Environment(BookingUndo.self) private var bookingUndo: BookingUndo?

    @Query
    private var userSettings: [UserSettings]

    @Query(
        sort: [
            SortDescriptor(\Transaction.date, order: .reverse),
            SortDescriptor(\Transaction.createdAt, order: .reverse)
        ]
    )
    private var allTransactions: [Transaction]

    /// The month chosen where the page was opened.
    private let selectedMonth: Date
    @State private var showingNewTransaction = false
    @State private var showingBudgetEditor = false
    @State private var editingTransaction: Transaction?
    @State private var transactionToDelete: Transaction?
    @State private var saveErrorMessage: String?

    init(budget: Budget, selectedDate: Date = .now) {
        self.budget = budget

        selectedMonth = Calendar.current.dateInterval(
            of: .month,
            for: selectedDate
        )?.start ?? selectedDate
    }

    var body: some View {
        let transactions = budgetTransactions
        let monthTransactions = transactions.filter { $0.isInMonth(of: selectedMonth) }

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Only for another month: the running one needs no name.
                if !selectedMonth.isInSameMonth(as: .now) {
                    Text(selectedMonth, format: .dateTime.month(.wide).year())
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                summaryCard(monthTransactions)
                historyCard(transactions)
                transactionsSection(monthTransactions)
                newTransactionButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 20)
            .designContentWidth()
        }
        .background(DesignColor.page.ignoresSafeArea())
        .navigationTitle(budget.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Budget bearbeiten", systemImage: "pencil") {
                    showingBudgetEditor = true
                }
            }
        }
        .tint(effectiveAccentColor)
        .sheet(isPresented: $showingBudgetEditor) {
            BudgetEditorView(budget: budget)
        }
        .sheet(isPresented: $showingNewTransaction) {
            TransactionEditorView(
                preselectedBudget: budget,
                initialDate: DayBudget.bookingDate(inMonth: selectedMonth),
                group: budget.group
            )
        }
        .sheet(isPresented: editingTransactionIsPresented) {
            if let editingTransaction {
                TransactionEditorView(
                    transaction: editingTransaction
                )
            }
        }
        .alert(
            "Buchung löschen?",
            isPresented: deleteConfirmationIsPresented,
            presenting: transactionToDelete
        ) { transaction in
            Button(
                "Löschen",
                role: .destructive
            ) {
                deleteTransaction(transaction)
            }

            Button(
                "Abbrechen",
                role: .cancel
            ) {
                transactionToDelete = nil
            }
        } message: { transaction in
            Text(verbatim: transaction.deletionMessage)
        }
        .saveErrorAlert(message: $saveErrorMessage)
        // The bar of the tab lies under this page.
        .modifier(OptionalBookingUndoBar(undo: bookingUndo))
    }

    // MARK: - Budgetübersicht

    private func summaryCard(_ monthTransactions: [Transaction]) -> some View {
        let figures = BudgetMonthFigures(budget: budget, transactions: monthTransactions)

        return BudgetSummaryView(
            limit: budget.limit(in: selectedMonth),
            currencyCode: currencyCode,
            figures: figures,
            status: status(used: figures.occupied, month: selectedMonth)
        )
    }

    private func historyCard(_ transactions: [Transaction]) -> some View {
        BudgetHistoryCard(
            history: BudgetMonthAmount.history(
                budget: budget,
                transactions: transactions,
                endingAt: selectedMonth
            ),
            currencyCode: currencyCode,
            status: { status(used: $0.used, month: $0.month) },
            accent: effectiveAccentColor
        )
    }

    private func status(used: Decimal, month: Date) -> MonthlyBudgetStatus {
        MonthlyBudgetStatus.of(budget, spent: used, month: month, settings: userSettings.first)
    }

    // MARK: - Buchungen

    private func transactionsSection(_ monthTransactions: [Transaction]) -> some View {
        VStack(spacing: 8) {
            SectionTitle(
                title: Text("Buchungen"),
                trailing: Text(monthTransactions.count, format: .number)
            )

            if monthTransactions.isEmpty {
                DesignCard {
                    Text("Keine Buchungen in diesem Monat")
                        .foregroundStyle(.secondary)
                }
            } else {
                RowCard(items: monthTransactions) { transaction in
                    transactionButton(transaction)
                }
            }
        }
    }

    private func transactionButton(
        _ transaction: Transaction
    ) -> some View {
        Button {
            editingTransaction = transaction
        } label: {
            BudgetTransactionRowView(
                transaction: transaction,
                budget: budget,
                currencyCode: currencyCode
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                editingTransaction = transaction
            } label: {
                Label(
                    "Bearbeiten",
                    systemImage: "pencil"
                )
            }

            Divider()

            Button(role: .destructive) {
                transactionToDelete = transaction
            } label: {
                Label(
                    "Löschen",
                    systemImage: "trash"
                )
            }
        }
    }

    private var newTransactionButton: some View {
        Button {
            showingNewTransaction = true
        } label: {
            Label("Neue Buchung", systemImage: "plus")
                .frame(maxWidth: .infinity)
        }
        .designButtonStyle()
        .controlSize(.large)
    }

    // MARK: - Filterung

    private var budgetTransactions: [Transaction] {
        allTransactions.filter { transaction in
            transaction.budget?
                .persistentModelID
                == budget.persistentModelID
        }
    }

    // MARK: - Bindings

    private var editingTransactionIsPresented:
        Binding<Bool> {
        Binding(
            get: {
                editingTransaction != nil
            },
            set: { isPresented in
                if !isPresented {
                    editingTransaction = nil
                }
            }
        )
    }

    private var deleteConfirmationIsPresented:
        Binding<Bool> {
        Binding(
            get: {
                transactionToDelete != nil
            },
            set: { isPresented in
                if !isPresented {
                    transactionToDelete = nil
                }
            }
        )
    }

    // MARK: - Aktionen

    private func deleteTransaction(
        _ transaction: Transaction
    ) {
        do {
            let repository = SwiftDataTransactionRepository(modelContext: modelContext)
            bookingUndo?.offer(try repository.delete(transaction))
        } catch TransactionRepositoryError.linkedContributionsUnavailable(let error) {
            AppLogger.persistence.error(
                "Zugehöriger Sparbeitrag konnte nicht geladen werden: \(error)"
            )
            saveErrorMessage = String(localized: "Der zugehörige Sparbeitrag konnte nicht geladen werden. Die Buchung wurde nicht gelöscht.")
        } catch {
            AppLogger.persistence.error(
                "Buchung konnte nicht gelöscht werden: \(error)"
            )
            saveErrorMessage = String(localized: "Die Buchung konnte nicht gelöscht werden.")
        }
        transactionToDelete = nil
    }

    // MARK: - Akzentfarbe

    private var effectiveAccentColor: Color {
        BrandColor.accent(
            rawValue: userSettings.first?.accentColorRawValue,
            customHex: userSettings.first?.customAccentHex ?? ""
        )
    }
}
