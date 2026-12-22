import SwiftData
import SwiftUI

@main
struct ElyraBudgetMacApp: App {
    private let container: ModelContainer

    init() {
        #if DEBUG
        // Prüfbilder arbeiten nie auf dem gespeicherten Stand.
        let inMemory = ProcessInfo.processInfo.environment["ELYRA_MAC_SNAPSHOT"] != nil
        #else
        let inMemory = false
        #endif
        container = MacStore.makeContainer(inMemory: inMemory)
        #if DEBUG
        MacSnapshot.scheduleIfRequested(container: container)
        #endif
    }

    var body: some Scene {
        WindowGroup("Elyra Budget") {
            MacRootView()
                .frame(minWidth: 820, minHeight: 520)
        }
        .modelContainer(container)
        .defaultSize(width: 1100, height: 720)
        .commands {
            SidebarCommands()
            // Ohne „Neues Fenster“: ⌘N legt eine Buchung an.
            CommandGroup(replacing: .newItem) {}
        }
    }
}
