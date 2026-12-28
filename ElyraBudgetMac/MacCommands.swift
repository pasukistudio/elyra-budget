import SwiftData
import SwiftUI

struct MacCommands: Commands {
    let model: MacModel
    let context: ModelContext
    @Environment(\.openWindow) private var openWindow

    /// Ein offenes Blatt wird nicht ersetzt, sonst ginge die Eingabe verloren.
    private var busy: Bool { model.sheet != nil }

    /// Holt das Hauptfenster zurück, falls nur die Einstellungen offen sind.
    private func show() {
        openWindow(id: "main")
    }

    private func present(_ sheet: MacSheet) {
        show()
        model.sheet = sheet
    }

    private var selectedTransaction: Transaction? {
        guard model.section == .transactions, model.transactionSelection.count == 1,
              let id = model.transactionSelection.first else { return nil }
        return try? context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.id == id })).first
    }

    var body: some Commands {
        SidebarCommands()
        InspectorCommands()
        // Ohne „Neues Fenster“: ⌘N legt eine Buchung an.
        CommandGroup(replacing: .newItem) {
            Group {
                Button("Neue Buchung …") { present(.transaction(nil)) }
                    .keyboardShortcut("n")
                Button("Neues Budget …") { present(.budget(nil)) }
                    .keyboardShortcut("b", modifiers: [.command, .option])
                Button("Neues Sparziel …") { present(.savings(nil)) }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                Button("Neue Fixkosten …") { present(.fixedCost(nil)) }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                Button("Neuer Bereich …") { present(.area(nil)) }
                    .keyboardShortcut("n", modifiers: [.command, .option])
            }
            .disabled(busy)
        }
        CommandGroup(replacing: .importExport) {
            Group {
                Button("CSV importieren …") { show(); MacDataActions.importCSV(context, model: model) }
                Button("CSV exportieren …") { MacDataActions.exportCSV(context, model: model) }
                Divider()
                Button("Sicherung exportieren …") { MacDataActions.exportBackup(context) }
                Button("Sicherung wiederherstellen …") { show(); MacDataActions.importBackup(context) }
            }
            .disabled(busy)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Suchen") {
                show()
                model.section = .transactions
                model.searchPresented = true
            }
            .keyboardShortcut("f")
            .disabled(busy)
            Button("Buchung bearbeiten …") {
                if let transaction = selectedTransaction { present(.transaction(transaction)) }
            }
            .keyboardShortcut("e")
            .disabled(busy || selectedTransaction == nil)
            Button("Buchung duplizieren") {
                if let transaction = selectedTransaction {
                    try? MacDuplicate.run(transaction, context: context)
                    model.month = .now
                }
            }
            .keyboardShortcut("d")
            .disabled(busy || selectedTransaction == nil)
        }
        CommandGroup(before: .sidebar) {
            Group {
                ForEach(Array(MacSection.allCases.enumerated()), id: \.element) { index, section in
                    Button(section.title) { show(); model.section = section }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
                Divider()
                Button("Voriger Monat") { model.shiftMonth(-1) }
                    .keyboardShortcut("[")
                Button("Nächster Monat") { model.shiftMonth(1) }
                    .keyboardShortcut("]")
                Button("Dieser Monat") { model.month = .now }
                    .keyboardShortcut("t")
                Divider()
            }
            .disabled(busy)
        }
        CommandGroup(before: .windowList) {
            Button("Elyra Budget") { show() }
                .keyboardShortcut("0")
        }
        CommandGroup(replacing: .help) {
            Link("Elyra Budget – Website", destination: URL(string: "https://pasukistudio.de")!)
        }
    }
}
