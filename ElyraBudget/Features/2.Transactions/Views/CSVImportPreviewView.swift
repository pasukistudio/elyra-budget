import SwiftUI

struct CSVImportPreviewView: View {
    let rows: [CSVImportRow]
    var skippedCount = 0
    /// Rows that look like bookings already in the app.
    var duplicateIDs: Set<UUID> = []
    /// Rows in another currency than their area. They are not imported.
    var otherCurrencyIDs: Set<UUID> = []
    /// The area each row goes into.
    var targets: [UUID: CSVImportTarget] = [:]
    /// Receives the rows to leave out.
    let onImport: (Set<UUID>) -> Void
    let onCancel: () -> Void
    @Environment(\.appCurrencyCode) private var currencyCode
    @State private var skipDuplicates = true

    private var importedRows: [CSVImportRow] {
        let skipped = skipDuplicates ? duplicateIDs.union(otherCurrencyIDs) : otherCurrencyIDs
        return rows.filter { !skipped.contains($0.id) }
    }

    private var importCount: Int { importedRows.count }

    /// The areas the imported rows go into, with how many each gets.
    private var targetCounts: [(target: CSVImportTarget, count: Int)] {
        let counts = importedRows.reduce(into: [CSVImportTarget: Int]()) { counts, row in
            if let target = targets[row.id] { counts[target, default: 0] += 1 }
        }
        // Without any area there is nothing to tell apart.
        guard counts.keys.contains(where: { $0.name != nil }) else { return [] }
        return counts
            .map { (target: $0.key, count: $0.value) }
            .sorted { ($0.target.name ?? "").localizedCaseInsensitiveCompare($1.target.name ?? "") == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("\(importCount) Buchungen werden importiert. Bestehende Buchungen bleiben unverändert.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if !duplicateIDs.isEmpty {
                        Toggle(isOn: $skipDuplicates) {
                            Text("\(duplicateIDs.count) mögliche Doppelbuchungen überspringen")
                        }
                        Text("Gleicher Tag, gleicher Titel und gleicher Betrag wie eine vorhandene Buchung.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if !otherCurrencyIDs.isEmpty {
                        Label {
                            Text("\(otherCurrencyIDs.count) Zeilen werden übersprungen, weil ihre Währung nicht die des Bereichs ist. Es wird nie umgerechnet.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                        }
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    }
                    if skippedCount > 0 {
                        Label {
                            Text("\(skippedCount) Zeilen wurden übersprungen, weil Datum, Titel oder Betrag nicht erkannt wurden.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                        }
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    }
                }

                if !targetCounts.isEmpty {
                    Section("Zielbereich") {
                        ForEach(targetCounts, id: \.target) { entry in
                            LabeledContent {
                                Text(entry.count, format: .number)
                            } label: {
                                if let name = entry.target.name {
                                    Text(verbatim: name)
                                } else {
                                    Text("Ohne Bereich")
                                }
                                if entry.target.isArchived {
                                    Label("Archiviert", systemImage: "archivebox")
                                        .foregroundStyle(.orange)
                                }
                            }
                            .accessibilityIdentifier("csv-import-target")
                        }
                    }
                }

                Section("Vorschau") {
                    ForEach(rows.prefix(50)) { row in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.title).font(.headline)
                                Text(row.date, format: .dateTime.day().month().year())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if duplicateIDs.contains(row.id) {
                                Image(systemName: "doc.on.doc")
                                    .foregroundStyle(.orange)
                                    .accessibilityLabel("Mögliche Doppelbuchung")
                            }
                            Text(row.amount, format: .currency(code: row.currencyCode ?? currencyCode))
                                .foregroundStyle(otherCurrencyIDs.contains(row.id) ? .secondary : .primary)
                        }
                    }
                }
            }
            .navigationTitle("CSV importieren")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Importieren") {
                        onImport(skipDuplicates ? duplicateIDs : [])
                    }
                    .disabled(importCount == 0)
                }
            }
        }
    }
}
