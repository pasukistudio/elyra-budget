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
                String(localized: "Die Sicherung ersetzt alles, was jetzt in der App ist. Vorher wird der jetzige Stand als „Vor der Wiederherstellung.json“ im Datenordner der App abgelegt."),
                button: String(localized: "Ersetzen"),
                destructive: true
              ) else { return }
        do {
            let data = try Data(contentsOf: url)
            let folder = URL.applicationSupportDirectory.appending(path: "ElyraBudgetMac")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try ElyraBudgetBackupService.exportData(from: context)
                .write(to: folder.appending(path: "Vor der Wiederherstellung.json"), options: .atomic)
            Task { await restore(data, into: context) }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private static func restore(_ data: Data, into context: ModelContext) async {
        do {
            // Ein laufender Abgleich schriebe seinen Stand ohne den Vermerk zurück.
            try await SyncCoordinator.shared.exclusively {
                let areas = try SyncEngine.areaKeys(in: context)
                try ElyraBudgetBackupService.importData(data, into: context)
                do {
                    try SyncEngine.noteImport(in: context, replacing: areas)
                } catch {
                    // Der Import selbst ist durch.
                    AppLogger.persistence.error("Import nicht für den Abgleich vermerkt: \(error.localizedDescription)")
                }
                // Ältere Sicherungen brauchen dieselben Schritte wie beim Start.
                MacMaintenance.run(context)
            }
            await SyncCoordinator.shared.syncAutomatically(context)
        } catch {
            NSAlert(error: error).runModal()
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
                TransactionImportService.targetGroup(named: row.groupName, in: groups, fallback: area)
            }
            let otherCurrency = TransactionImportService.rowsInOtherCurrency(result.rows) {
                target($0)?.currencyRawValue ?? "EUR"
            }
            let usable = result.rows.filter { !otherCurrency.contains($0.id) }
            // So fällt auf, wenn dieselbe Datei zweimal importiert wird.
            let duplicates = TransactionImportService.likelyDuplicates(
                usable, existing: try context.fetch(FetchDescriptor<Transaction>())
            )
            let skipped = result.skippedCount + otherCurrency.count
            var notes: [String] = []
            if skipped > 0 { notes.append(String(localized: "\(skipped) Zeilen werden übersprungen.")) }
            guard !usable.isEmpty else {
                inform(String(localized: "Nichts zu importieren"), notes.joined(separator: " "))
                return
            }
            var skipsDuplicates = false
            let checkbox = NSButton(
                checkboxWithTitle: String(localized: "\(duplicates.count) mögliche Dubletten überspringen"),
                target: nil, action: nil
            )
            checkbox.state = .on
            guard confirm(
                String(localized: "\(usable.count) Buchungen importieren?"),
                notes.joined(separator: " "),
                button: String(localized: "Importieren"),
                accessory: duplicates.isEmpty ? nil : checkbox
            ) else { return }
            skipsDuplicates = !duplicates.isEmpty && checkbox.state == .on
            let drafts = usable.filter { !skipsDuplicates || !duplicates.contains($0.id) }.map { row in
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

    private static func confirm(
        _ title: String, _ text: String, button: String,
        destructive: Bool = false, accessory: NSView? = nil
    ) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.accessoryView = accessory
        let confirm = alert.addButton(withTitle: button)
        let cancel = alert.addButton(withTitle: String(localized: "Abbrechen"))
        if destructive {
            // Die Eingabetaste darf nichts Unumkehrbares auslösen.
            alert.alertStyle = .critical
            confirm.hasDestructiveAction = true
            confirm.keyEquivalent = ""
            cancel.keyEquivalent = "\r"
        }
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func inform(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    private static func attempt(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
