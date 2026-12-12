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
    @Query var userSettings: [UserSettings]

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
    @State var showingDayFilter = false
    @State var draftDay = Date()
    @State var selectedBudgetFilter: TransactionBudgetFilter = .all
    @State var selectedTransactionType: TransactionType?
    @State var searchText = ""
    @FocusState var searchFieldFocused: Bool

    /// All bookings of the chosen area, before month, search and filters.
    var areaTransactions: [Transaction] {
        transactions.filter {
            AreaScope.contains($0.effectiveGroup, selected: selectedGroup, currencyCode: currencyCode)
        }
    }

    /// All bookings of the month in the chosen area, before search and
    /// filters. The export takes these, as its file name promises.
    var monthTransactions: [Transaction] {
        areaTransactions.filter { $0.date.isInSameMonth(as: selectedDate) }
    }

    var listFilter: TransactionListFilter {
        TransactionListFilter(
            month: selectedDate,
            day: dayFilterEnabled ? selectedDay : nil,
            budget: selectedBudgetFilter,
            type: selectedTransactionType,
            searchText: showingSearch ? searchText : ""
        )
    }

    var accentColor: Color {
        BrandColor.accent(
            rawValue: userSettings.first?.accentColorRawValue,
            customHex: userSettings.first?.customAccentHex ?? ""
        )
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
            if showingSearch {
                searchBar
            }
            transactionList
        }
        .onChange(of: showingSearch) { _, isPresented in
            searchFieldFocused = isPresented
            if !isPresented {
                searchText = ""
            }
        }
        .onChange(of: selectedDate) { _, newDate in
            // Choosing a month leaves the search, which spans all of them.
            showingSearch = false
            guard dayFilterEnabled else { return }
            selectedDay = newDate
        }
        .onChange(of: selectedGroup?.id) { _, _ in
            selectedBudgetFilter = .all
        }
        .sheet(isPresented: $showingDayFilter) {
            dayFilterSheet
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
