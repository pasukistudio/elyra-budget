import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct TransactionsView: View {
    @Binding var selectedDate: Date
    @Binding var selectedGroup: BudgetGroup?
    @Binding var requestedToolbarAction: TransactionToolbarAction?
    @Binding var showingSearch: Bool
    /// The chosen day, shared with the overview.
    @Binding var selectedDay: Date?
    let openCalendar: () -> Void
    let onNewTransaction: () -> Void
    @Environment(\.appCurrencyCode) var currencyCode
    @Environment(ProAccessManager.self) var proAccess
    @Environment(BookingUndo.self) var bookingUndo: BookingUndo?
    @ScaledMetric(relativeTo: .largeTitle) private var exportIconSize: CGFloat = 44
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
    @State var selectedBudgetFilter: TransactionBudgetFilter = .all
    @State var selectedTransactionType: TransactionType?
    @State var searchText = ""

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
            day: selectedDay,
            budget: selectedBudgetFilter,
            type: selectedTransactionType,
            searchText: searchText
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

    init(
        selectedDate: Binding<Date>,
        selectedGroup: Binding<BudgetGroup?> = .constant(nil),
        requestedToolbarAction: Binding<TransactionToolbarAction?> = .constant(nil),
        showingSearch: Binding<Bool> = .constant(false),
        selectedDay: Binding<Date?> = .constant(nil),
        openCalendar: @escaping () -> Void = {},
        onNewTransaction: @escaping () -> Void = {}
    ) {
        _selectedDate = selectedDate
        _selectedGroup = selectedGroup
        _requestedToolbarAction = requestedToolbarAction
        _showingSearch = showingSearch
        _selectedDay = selectedDay
        self.openCalendar = openCalendar
        self.onNewTransaction = onNewTransaction
    }

    var body: some View {
        transactionList
        // Appears on pulling the list down.
        .searchable(
            text: $searchText,
            isPresented: $showingSearch,
            placement: .navigationBarDrawer(displayMode: .automatic),
            prompt: Text("Alle Monate durchsuchen")
        )
        .onChange(of: showingSearch) { _, isPresented in
            if !isPresented {
                searchText = ""
            }
        }
        // Choosing a month or a day leaves the search, which spans all of them.
        .onChange(of: selectedDate) { _, _ in
            showingSearch = false
        }
        .onChange(of: selectedDay) { _, _ in
            showingSearch = false
        }
        .onChange(of: selectedGroup?.id) { _, _ in
            selectedBudgetFilter = .all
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
                        .font(.system(size: exportIconSize))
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
                targets: importTargets,
                onImport: importRowsIntoStore(excluding:),
                onCancel: { showingImportPreview = false }
            )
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
