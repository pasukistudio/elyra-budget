import AppKit
import SwiftData
import SwiftUI

@main
struct ElyraBudgetMacApp: App {
    @Environment(\.scenePhase) private var scenePhase
    private let container: ModelContainer
    @State private var model = MacModel()
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    @AppStorage(MacMenuBar.key) private var showsMenuBar = true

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
        // Am Programm, nicht am Fenster: die Menüleiste läuft ohne Fenster weiter.
        if !inMemory { MacBackgroundSync.shared.start(container.mainContext) }
        #if DEBUG
        MacSnapshot.scheduleIfRequested(container: container)
        #endif
    }

    /// SwiftUI schreibt den Wert laufend zurück; ohne den Vergleich löst jeder
    /// Schreibvorgang den nächsten aus und die App rechnet ohne Ende.
    private var menuBarInserted: Binding<Bool> {
        Binding(get: { showsMenuBar }, set: { if $0 != showsMenuBar { showsMenuBar = $0 } })
    }

    var body: some Scene {
        Window("Elyra Budget", id: "main") {
            MacRootView()
                .frame(minWidth: 900, minHeight: 560)
                .environment(model)
                .modifier(MacAppearance())
                .accountTakeover()
                .onAppear { MacMaintenance.run(container.mainContext) }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    model.refreshToday()
                    MacMaintenance.run(container.mainContext)
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                    model.refreshToday()
                }
        }
        .modelContainer(container)
        .defaultSize(width: 1180, height: 760)
        .commands { MacCommands(model: model, context: container.mainContext) }

        MenuBarExtra("Elyra Budget", systemImage: "chart.pie.fill", isInserted: menuBarInserted) {
            MacMenuBar()
                .environment(model)
                .modifier(MacAppearance())
        }
        .menuBarExtraStyle(.window)
        .modelContainer(container)

        Settings {
            MacSettingsView()
                .environment(model)
                .modifier(MacAppearance())
        }
        .modelContainer(container)
    }
}

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// Mit dem Zeichen in der Menüleiste läuft die App ohne Fenster weiter.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(UserDefaults.standard.object(forKey: MacMenuBar.key) as? Bool ?? true)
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
