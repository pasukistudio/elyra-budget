import AppKit
import SwiftData
import SwiftUI

@main
struct ElyraBudgetMacApp: App {
    @Environment(\.scenePhase) private var scenePhase
    private let container: ModelContainer
    @State private var model = MacModel()

    init() {
        #if DEBUG
        // Prüfbilder und Demo-Start arbeiten nie auf dem gespeicherten Stand.
        let environment = ProcessInfo.processInfo.environment
        let inMemory = environment["ELYRA_MAC_SNAPSHOT"] != nil || environment["ELYRA_MAC_DEMO"] != nil
        #else
        let inMemory = false
        #endif
        // Wie beim ersten Start auf iOS: die Daten liegen auf dem Gerät und
        // gehen mit der ersten Anmeldung ins Konto.
        if !inMemory, !AccountState.hasUsedAccount(), !AccountState.isAccountOnly() {
            AccountState.startAccountOnly()
        }
        container = MacStore.makeContainer(inMemory: inMemory)
        #if DEBUG
        MacSnapshot.scheduleIfRequested(container: container)
        #endif
    }

    var body: some Scene {
        Window("Elyra Budget", id: "main") {
            MacRootView()
                .frame(minWidth: 900, minHeight: 560)
                .environment(model)
                .modifier(MacAppearance())
                .backendSync()
                .accountTakeover()
                .onAppear { MacMaintenance.run(container.mainContext) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { MacMaintenance.run(container.mainContext) }
                }
        }
        .modelContainer(container)
        .defaultSize(width: 1180, height: 760)
        .commands { MacCommands(model: model, context: container.mainContext) }

        Settings {
            MacSettingsView()
                .environment(model)
                .modifier(MacAppearance())
        }
        .modelContainer(container)
    }
}

/// Akzentfarbe und Hell/Dunkel aus den Einstellungen.
struct MacAppearance: ViewModifier {
    @Query private var settings: [UserSettings]

    func body(content: Content) -> some View {
        content
            .tint(MacAccent.color(settings.first))
            .onChange(of: settings.first?.appearanceRawValue, initial: true) { _, value in
                switch value.flatMap(AppAppearance.init(rawValue:)) {
                case .light: NSApp.appearance = NSAppearance(named: .aqua)
                case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
                default: NSApp.appearance = nil
                }
            }
    }
}
