import AppKit
import SwiftData
import UniformTypeIdentifiers

/// Sicherung und CSV, mit den Dateidialogen des Systems.
@MainActor
enum MacDataActions {
    static func exportBackup(_ context: ModelContext) {
        guard let url = saveURL(name: "Elyra Budget.json", type: .json) else { return }
        attempt { try ElyraBudgetBackupService.exportData(from: context).write(to: url, options: .atomic) }
    }

    static func importBackup(_ context: ModelContext) {
        guard let url = openURL(.json),
              confirm(
                String(localized: "Alle Daten ersetzen?"),
                String(localized: "Die Sicherung ersetzt alles, was jetzt in der App ist."),
                button: String(localized: "Ersetzen")
              ) else { return }
        attempt {
            try ElyraBudgetBackupService.importData(try Data(contentsOf: url), into: context)
        }
    }

    static func exportCSV(_ context: ModelContext, model: MacModel) {
        guard let url = saveURL(name: "Elyra Budget.csv", type: .commaSeparatedText) else { return }
        attempt {
            let area = model.area(in: try context.fetch(FetchDescriptor<BudgetGroup>(sortBy: [SortDescriptor(\.sortOrder)])))
            let transactions = try context.fetch(FetchDescriptor<Transaction>())
                .filter { inArea($0.effectiveGroup, area) }
            let text = TransactionExportService.csv(
                transactions: transactions,
                calendar: .autoupdatingCurrent,
                currencyCode: area?.currencyRawValue ?? "EUR"
            )
            // Die Signatur sagt Excel, dass die Datei UTF-8 ist.
            try Data(("\u{FEFF}" + text).utf8).write(to: url, options: .atomic)
        }
    }

    static func importCSV(_ context: ModelContext, model: MacModel) {
        guard let url = openURL(.commaSeparatedText) else { return }
        attempt {
            let result = try TransactionImportService.parse(data: try Data(contentsOf: url))
            let groups = try context.fetch(FetchDescriptor<BudgetGroup>(sortBy: [SortDescriptor(\.sortOrder)]))
            let budgets = try context.fetch(FetchDescriptor<Budget>())
            let area = model.area(in: groups)
            func target(_ row: CSVImportRow) -> BudgetGroup? {
                row.groupName.flatMap { name in
                    groups.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                } ?? area
            }
            let otherCurrency = TransactionImportService.rowsInOtherCurrency(result.rows) {
                target($0)?.currencyRawValue ?? "EUR"
            }
            let drafts = result.rows.filter { !otherCurrency.contains($0.id) }.map { row in
                let group = target(row)
                let budget = row.budgetName.flatMap { name in
                    budgets.first {
                        $0.name.caseInsensitiveCompare(name) == .orderedSame && $0.group === group
                    }
                }
                return TransactionDraft(
                    title: row.title, amount: row.amount, date: row.date, note: row.note,
                    type: row.type, budget: budget, group: group
                )
            }
            let skipped = result.skippedCount + otherCurrency.count
            guard confirm(
                String(localized: "\(drafts.count) Buchungen importieren?"),
                skipped == 0 ? "" : String(localized: "\(skipped) Zeilen werden übersprungen."),
                button: String(localized: "Importieren")
            ) else { return }
            try SwiftDataTransactionRepository(modelContext: context)
                .importTransactions(drafts, roundUp: try context.roundUp())
        }
    }

    private static func saveURL(name: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func openURL(_ type: UTType) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [type]
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func confirm(_ title: String, _ text: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: String(localized: "Abbrechen"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func attempt(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
