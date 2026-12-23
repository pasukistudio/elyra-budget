import AppKit
import SwiftData
import SwiftUI

/// Das Einstellungsfenster (⌘,).
struct MacSettingsView: View {
    var body: some View {
        TabView {
            Tab("Allgemein", systemImage: "gearshape") { MacGeneralSettings().frame(height: 230) }
            Tab("Konto", systemImage: "person.crop.circle") {
                MacAccountSettings()
            }
            // Hoch genug für das Blatt eines Bereichs.
            Tab("Bereiche", systemImage: "square.stack") { MacAreaSettings().frame(height: 560) }
            Tab("Daten", systemImage: "externaldrive") { MacDataSettings().frame(height: 260) }
        }
        .frame(width: 520)
    }
}

private struct MacGeneralSettings: View {
    @Environment(\.modelContext) private var context
    @Query private var settings: [UserSettings]
    @AppStorage(MacMenuBar.key) private var showsMenuBar = true

    var body: some View {
        Form {
            Section {
                Toggle("In der Menüleiste anzeigen", isOn: $showsMenuBar)
            }
            if let value = settings.first {
                Picker("Erscheinungsbild", selection: binding(value, \.appearanceRawValue)) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Picker("Akzentfarbe", selection: Binding(
                    get: { MacAccent.hex(value) },
                    set: { hex in
                        value.accentColorRawValue = hex == BrandColor.lightHex
                            ? AppAccentColor.blue.rawValue : AppAccentColor.custom.rawValue
                        value.customAccentHex = hex
                        save(value)
                    }
                )) {
                    MacSwatchLabel(title: String(localized: "Elyra-Grün"), hex: BrandColor.lightHex)
                        .tag(BrandColor.lightHex)
                    ForEach(ColorPreset.allCases) { MacSwatchLabel(title: String(localized: $0.title), hex: $0.hex).tag($0.hex) }
                    if MacAccent.hex(value) != BrandColor.lightHex,
                       !ColorPreset.allCases.contains(where: { $0.hex == MacAccent.hex(value) }) {
                        Text("Eigene").tag(MacAccent.hex(value))
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func binding(_ value: UserSettings, _ key: ReferenceWritableKeyPath<UserSettings, String>) -> Binding<String> {
        Binding(get: { value[keyPath: key] }, set: { value[keyPath: key] = $0; save(value) })
    }

    private func save(_ value: UserSettings) {
        value.updatedAt = .now
        try? context.save()
    }
}

private struct MacAreaSettings: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]
    @State private var editing: BudgetGroup?
    @State private var adding = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(groups) { group in
                HStack(spacing: 10) {
                    MacIcon(symbol: group.iconName, hex: group.iconColorHex, size: 24)
                    Text(group.name)
                    Text(group.currencyRawValue).foregroundStyle(.secondary)
                    Spacer()
                    if group.isArchived {
                        Button("Fortsetzen") {
                            do {
                                try SwiftDataBudgetGroupRepository(modelContext: context)
                                    .restore(group, sortOrder: groups.count)
                            } catch {
                                failed = true
                            }
                        }
                    } else {
                        Button("Bearbeiten …") { editing = group }
                    }
                }
            }
            Divider()
            Button("Neuer Bereich …") { adding = true }
                .padding(10)
        }
        .sheet(item: $editing) { MacAreaEditor(area: $0) }
        .sheet(isPresented: $adding) { MacAreaEditor(area: nil) }
        .alert("Speichern fehlgeschlagen", isPresented: $failed) {}
    }
}

private struct MacDataSettings: View {
    @Environment(\.modelContext) private var context
    @Environment(MacModel.self) private var model

    var body: some View {
        Form {
            Section("Sicherung") {
                LabeledContent("Alle Daten in eine Datei schreiben") {
                    Button("Exportieren …") { MacDataActions.exportBackup(context) }
                }
                LabeledContent("Alle Daten aus einer Datei ersetzen") {
                    Button("Wiederherstellen …") { MacDataActions.importBackup(context) }
                }
            }
            Section("CSV") {
                LabeledContent("Buchungen des gezeigten Bereichs") {
                    Button("Exportieren …") { MacDataActions.exportCSV(context, model: model) }
                    Button("Importieren …") { MacDataActions.importCSV(context, model: model) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

enum MacAccent {
    /// Im Dunkelmodus heller, damit Knöpfe lesbar bleiben.
    static func color(_ settings: UserSettings?) -> Color {
        let hex = hex(settings)
        guard hex != BrandColor.lightHex else { return Color("AccentColor") }
        return Color(nsColor: NSColor(name: nil) { appearance in
            let base = NSColor(Color(hexString: hex))
            guard appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua else { return base }
            return base.usingColorSpace(.sRGB)?.blended(withFraction: 0.35, of: .white) ?? base
        })
    }

    static func hex(_ settings: UserSettings?) -> String {
        guard let settings, let accent = AppAccentColor(rawValue: settings.accentColorRawValue),
              accent != .blue else { return BrandColor.lightHex }
        return accent.preset?.hex ?? settings.customAccentHex
    }
}
