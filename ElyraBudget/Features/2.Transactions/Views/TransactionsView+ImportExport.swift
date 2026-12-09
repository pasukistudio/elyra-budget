import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// CSV/PDF-Export, CSV-Import und Werkzeugmenü.
extension TransactionsView {
    func export(format: TransactionExportFormat) {
        guard proAccess.hasPro else {
            showingProUpgrade = true
            return
        }

        do {
            let url = try TransactionExportService.write(
                transactions: monthTransactions,
                month: selectedDate,
                currencyCode: currencyCode,
                format: format
            )
            exportFile = ExportFile(url: url)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }

    func handleToolbarAction(_ action: TransactionToolbarAction) {
        switch action {
        case .exportCSV:
            export(format: .csv)
        case .exportPDF:
            export(format: .pdf)
        case .importCSV:
            beginImport()
        case .recurringTransactions:
            if proAccess.hasPro {
                showingRecurringTransactions = true
            } else {
                showingProUpgrade = true
            }
        }
    }

    func beginImport() {
        guard proAccess.hasPro else {
            showingProUpgrade = true
            return
        }
        showingImporter = true
    }

    func handleImport(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer {
                if hasAccess { url.stopAccessingSecurityScopedResource() }
            }
            let result = try TransactionImportService.parse(data: Data(contentsOf: url))
            importRows = result.rows
            importSkippedCount = result.skippedCount
            showingImportPreview = true
        } catch {
            importErrorMessage = error.localizedDescription
        }
    }

    /// The area a row goes into: the one it names, otherwise the one on screen.
    func importTarget(of row: CSVImportRow) -> BudgetGroup? {
        row.groupName.flatMap { name in
            budgetGroups.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        } ?? selectedGroup
    }

    /// Rows in a currency other than their area's; the preview says so and they are not imported.
    var importRowsInOtherCurrency: Set<UUID> {
        TransactionImportService.rowsInOtherCurrency(importRows) { importTarget(of: $0)?.currencyRawValue ?? currencyCode }
    }

    func importRowsIntoStore(excluding excluded: Set<UUID> = []) {
        let leftOut = excluded.union(importRowsInOtherCurrency)
        let drafts = importRows.filter { !leftOut.contains($0.id) }.map { row in
            let group = importTarget(of: row)
            let budget = row.budgetName.flatMap { name in
                budgets.first {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                        && (group == nil || $0.group === group)
                }
            }
            return TransactionDraft(
                title: row.title,
                amount: row.amount,
                date: row.date,
                note: row.note,
                type: row.type,
                budget: budget,
                group: group
            )
        }

        do {
            try SwiftDataTransactionRepository(modelContext: modelContext).importTransactions(
                drafts,
                roundUp: RoundUpContext(
                    savingsGoals: savingsGoals,
                    contributions: savingsContributions
                )
            )
            importRows = []
            importSkippedCount = 0
            showingImportPreview = false
        } catch TransactionRepositoryError.roundUpFailed {
            importErrorMessage = String(localized: "Die importierten Buchungen konnten nicht aufgerundet werden.")
        } catch {
            importErrorMessage = String(localized: "Die Buchungen konnten nicht gespeichert werden.")
        }
    }
}
