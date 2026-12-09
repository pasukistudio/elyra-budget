import SwiftUI

struct CSVImportPreviewView: View {
    let rows: [CSVImportRow]
    var skippedCount = 0
    /// Rows that look like bookings already in the app.
    var duplicateIDs: Set<UUID> = []
    /// Rows in another currency than their area. They are not imported.
    var otherCurrencyIDs: Set<UUID> = []
    /// Receives the rows to leave out.
    let onImport: (Set<UUID>) -> Void
    let onCancel: () -> Void
    @Environment(\.appCurrencyCode) private var currencyCode
    @State private var skipDuplicates = true

    private var importCount: Int {
        let skipped = skipDuplicates ? duplicateIDs.union(otherCurrencyIDs) : otherCurrencyIDs
        return rows.count - skipped.count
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
