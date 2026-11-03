import OSLog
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
                transactions: displayedTransactions,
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

    var transactionToolsMenu: some View {
        Menu {
            Button {
                export(format: .csv)
            } label: {
                Label("CSV exportieren", systemImage: "tablecells")
            }
            Button {
                export(format: .pdf)
            } label: {
                Label("PDF exportieren", systemImage: "doc.richtext")
            }
            Divider()
            Button {
                beginImport()
            } label: {
                Label("CSV importieren", systemImage: "square.and.arrow.down")
            }
            Button {
                if proAccess.hasPro {
                    showingRecurringTransactions = true
                } else {
                    showingProUpgrade = true
                }
            } label: {
                Label("Wiederkehrende Buchungen", systemImage: "arrow.triangle.2.circlepath")
            }
        } label: {
            Label("Import / Export", systemImage: "arrow.up.arrow.down")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityLabel("Import und Export")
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
            importRows = try TransactionImportService.parse(data: Data(contentsOf: url))
            showingImportPreview = true
        } catch {
            importErrorMessage = error.localizedDescription
        }
    }

    func importRowsIntoStore() {
        for row in importRows {
            let group = row.groupName.flatMap { name in
                budgetGroups.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            } ?? selectedGroup
            let budget = row.budgetName.flatMap { name in
                budgets.first {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                        && (group == nil || $0.group === group)
                }
            }
            let transaction = Transaction(
                title: row.title,
                amount: row.amount,
                date: row.date,
                note: row.note,
                type: row.type,
                budget: budget,
                group: group
            )
            // Keep the imported transaction and any generated round-up
            // contribution in the same final save operation.
            modelContext.insert(transaction)
            do {
                try TransactionRoundUpService.applyIfNeeded(
                    to: transaction,
                    group: group,
                    savingsGoals: savingsGoals,
                    contributions: savingsContributions,
                    modelContext: modelContext,
                    persistImmediately: false
                )
            } catch {
                importErrorMessage = "Die importierten Buchungen konnten nicht aufgerundet werden."
                return
            }
        }

        do {
            try modelContext.save()
            importRows = []
            showingImportPreview = false
        } catch {
            modelContext.rollback()
            importErrorMessage = "Die Buchungen konnten nicht gespeichert werden."
        }
    }
}
