import SwiftUI

struct CSVImportPreviewView: View {
    let rows: [CSVImportRow]
    var skippedCount = 0
    /// Rows that look like bookings already in the app.
    var duplicateIDs: Set<UUID> = []
    /// Receives the rows to leave out.
    let onImport: (Set<UUID>) -> Void
    let onCancel: () -> Void
    @Environment(\.appCurrencyCode) private var currencyCode
    @State private var skipDuplicates = true

    private var importCount: Int {
        skipDuplicates ? rows.count - duplicateIDs.count : rows.count
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Group {
                        if importCount == 1 {
                            Text("1 Buchung wird importiert. Bestehende Buchungen bleiben unverändert.")
                        } else {
                            Text("\(importCount) Buchungen werden importiert. Bestehende Buchungen bleiben unverändert.")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if !duplicateIDs.isEmpty {
                        Toggle(isOn: $skipDuplicates) {
                            if duplicateIDs.count == 1 {
                                Text("1 mögliche Doppelbuchung überspringen")
                            } else {
                                Text("\(duplicateIDs.count) mögliche Doppelbuchungen überspringen")
                            }
                        }
                        Text("Gleicher Tag, gleicher Titel und gleicher Betrag wie eine vorhandene Buchung.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if skippedCount > 0 {
                        Label {
                            if skippedCount == 1 {
                                Text("1 Zeile wurde übersprungen, weil Datum, Titel oder Betrag nicht erkannt wurden.")
                            } else {
                                Text("\(skippedCount) Zeilen wurden übersprungen, weil Datum, Titel oder Betrag nicht erkannt wurden.")
                            }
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
                            Text(row.amount, format: .currency(code: currencyCode))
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
