import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct TransactionsView: View {
    @Binding var selectedDate: Date
    @Binding var selectedGroup: BudgetGroup?
    @Binding var requestedToolbarAction: TransactionToolbarAction?
    @Binding var showingSearch: Bool
    let onNewTransaction: () -> Void
    @Environment(\.appCurrencyCode) var currencyCode
    @Environment(ProAccessManager.self) var proAccess
    @Environment(\.modelContext)
    var modelContext

    @Query(
        sort: [
            SortDescriptor(
                \Transaction.date,
                order: .reverse
            ),
            SortDescriptor(
                \Transaction.createdAt,
                order: .reverse
            )
        ]
    )
    var transactions: [Transaction]
    @Query var budgets: [Budget]
    @Query var budgetGroups: [BudgetGroup]
    @Query var savingsGoals: [SavingsGoal]
    @Query var savingsContributions: [SavingsContribution]

    @State var editingTransaction: Transaction?
    @State var transactionToDelete: Transaction?
    @State var saveErrorMessage: String?
    @State var showingProUpgrade = false
    @State var exportFile: ExportFile?
    @State var exportErrorMessage: String?
    @State var showingImporter = false
    @State var importRows: [CSVImportRow] = []
    @State var importSkippedCount = 0
    @State var showingImportPreview = false
    @State var importErrorMessage: String?
    @State var showingRecurringTransactions = false
    @State var dayFilterEnabled = false
    @State var selectedDay = Date()
    @State var showingFilters = false
    @State var selectedBudgetFilter: TransactionBudgetFilter = .all
    @State var selectedTransactionType: TransactionType?
    @State var searchText = ""
    @FocusState var searchFieldFocused: Bool

    /// All bookings of the month in the chosen area, before search and
    /// filters. The export takes these, as its file name promises.
    var monthTransactions: [Transaction] {
        transactions.filter {
            $0.date.isInSameMonth(as: selectedDate)
                && (AreaScope.contains($0.effectiveGroup, selected: selectedGroup, currencyCode: currencyCode))
        }
    }

    var displayedTransactions: [Transaction] {
        monthTransactions.filter { transaction in
            let matchesDay = !dayFilterEnabled || Calendar.autoupdatingCurrent.isDate(
                transaction.date,
                inSameDayAs: selectedDay
            )
            let matchesBudget: Bool = switch selectedBudgetFilter {
            case .all:
                true
            case .withoutBudget:
                transaction.budget == nil
            case .budget(let budgetID):
                transaction.budget?.id == budgetID
            }
            let matchesType = selectedTransactionType == nil
                || transaction.type == selectedTransactionType
            let matchesSearch = normalizedSearchText.isEmpty
                || searchableText(for: transaction).contains(normalizedSearchText)
            return matchesDay && matchesBudget && matchesType && matchesSearch
        }
    }

    var normalizedSearchText: String {
        searchText
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: .current
            )
            .filter { !$0.isWhitespace }
    }

    func searchableText(for transaction: Transaction) -> String {
        [
            transaction.title,
            transaction.note,
            transaction.budget?.name ?? "",
            transaction.type.title
        ]
        .joined(separator: " ")
        .folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
        .filter { !$0.isWhitespace }
    }

    var availableBudgetFilters: [Budget] {
        budgets
            .filter { AreaScope.contains($0.group, selected: selectedGroup, currencyCode: currencyCode) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var selectedMonthDateRange: ClosedRange<Date> {
        let calendar = Calendar.autoupdatingCurrent
        let start = calendar.date(
            from: calendar.dateComponents([.year, .month], from: selectedDate)
        ) ?? selectedDate
        let end = calendar.date(
            byAdding: DateComponents(month: 1, second: -1),
            to: start
        ) ?? selectedDate
        return start ... end
    }

    init(
        selectedDate: Binding<Date>,
        selectedGroup: Binding<BudgetGroup?> = .constant(nil),
        requestedToolbarAction: Binding<TransactionToolbarAction?> = .constant(nil),
        showingSearch: Binding<Bool> = .constant(false),
        onNewTransaction: @escaping () -> Void = {}
    ) {
        _selectedDate = selectedDate
        _selectedGroup = selectedGroup
        _requestedToolbarAction = requestedToolbarAction
        _showingSearch = showingSearch
        self.onNewTransaction = onNewTransaction
    }

    var body: some View {
        VStack(spacing: 0) {
            dayFilterBar

            Group {
                if displayedTransactions.isEmpty {
                    emptyState
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    transactionList
                        .transition(.opacity)
                }
            }
        }
        .animation(.snappy(duration: 0.3), value: displayedTransactions.isEmpty)
        .onChange(of: showingSearch) { _, isPresented in
            searchFieldFocused = isPresented
        }
        .onChange(of: selectedDate) { _, newDate in
            guard dayFilterEnabled else { return }
            selectedDay = newDate
        }
        .onChange(of: selectedGroup?.id) { _, _ in
            selectedBudgetFilter = .all
        }
        .sheet(isPresented: $showingFilters) {
            filterSheet
        }
        .onChange(of: requestedToolbarAction) { _, action in
            guard let action else { return }
            handleToolbarAction(action)
            requestedToolbarAction = nil
        }
        .sheet(
            isPresented: editingTransactionIsPresented
        ) {
            if let editingTransaction {
                TransactionEditorView(
                    transaction: editingTransaction,
                    group: selectedGroup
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
        .sheet(isPresented: $showingProUpgrade) {
            ProUpgradeView(feature: String(localized: "CSV- und PDF-Export"))
        }
        .sheet(item: $exportFile) { file in
            NavigationStack {
                VStack(spacing: 18) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.green)
                    Text("Export bereit")
                        .font(.title3.bold())
                    Text("Teile die Datei oder speichere sie in der Dateien-App.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    ShareLink(item: file.url) {
                        Label("Datei teilen", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(24)
                .navigationTitle("Export")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { exportFile = nil }
                    }
                }
            }
        }
        .alert("Export nicht möglich", isPresented: Binding(
            get: { exportErrorMessage != nil },
            set: { if !$0 { exportErrorMessage = nil } }
        )) {
            Button("OK") { exportErrorMessage = nil }
        } message: {
            Text(exportErrorMessage ?? String(localized: "Die Datei konnte nicht erstellt werden."))
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.commaSeparatedText, .text, .data],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .sheet(isPresented: $showingImportPreview) {
            CSVImportPreviewView(
                rows: importRows,
                skippedCount: importSkippedCount,
                duplicateIDs: TransactionImportService.likelyDuplicates(importRows, existing: transactions),
                otherCurrencyIDs: importRowsInOtherCurrency,
                onImport: importRowsIntoStore(excluding:),
                onCancel: { showingImportPreview = false }
            )
        }
        .sheet(isPresented: $showingRecurringTransactions) {
            RecurringTransactionsView(selectedGroup: selectedGroup)
        }
        .alert("CSV-Import nicht möglich", isPresented: Binding(
            get: { importErrorMessage != nil },
            set: { if !$0 { importErrorMessage = nil } }
        )) {
            Button("OK") { importErrorMessage = nil }
        } message: {
            Text(importErrorMessage ?? String(localized: "Die Datei konnte nicht importiert werden."))
        }
    }
}
