import SwiftData
import SwiftUI

struct MacCommands: Commands {
    let model: MacModel
    let context: ModelContext

    var body: some Commands {
        SidebarCommands()
        // Ohne „Neues Fenster“: ⌘N legt eine Buchung an.
        CommandGroup(replacing: .newItem) {
            Button("Neue Buchung") { model.sheet = .transaction(nil) }
                .keyboardShortcut("n")
            Button("Neues Budget") { model.sheet = .budget(nil) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            Button("Neues Sparziel") { model.sheet = .savings(nil) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("Neue Fixkosten") { model.sheet = .fixedCost(nil) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Neuer Bereich") { model.sheet = .area(nil) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .importExport) {
            Button("CSV importieren …") { MacDataActions.importCSV(context, model: model) }
            Button("CSV exportieren …") { MacDataActions.exportCSV(context, model: model) }
            Divider()
            Button("Sicherung exportieren …") { MacDataActions.exportBackup(context) }
            Button("Sicherung wiederherstellen …") { MacDataActions.importBackup(context) }
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(MacSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.title) { model.section = section }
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
    }
}
