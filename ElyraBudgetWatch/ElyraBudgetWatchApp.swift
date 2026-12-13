import SwiftUI

@main
struct ElyraBudgetWatchApp: App {
    @State private var store: WatchStore
    @Environment(\.scenePhase) private var scenePhase

    /// Die Verbindung beginnt mit dem Start der App, nicht erst mit der
    /// Oberfläche: im Hintergrund gibt es keine.
    init() {
        let store = WatchStore()
        store.start()
        _store = State(initialValue: store)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                // Die Komplikation „Ausgabe“.
                .onOpenURL { url in
                    if url == WatchLink.addExpense { store.wantsCapture = true }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.requestRefresh()
                        store.flush()
                    } else {
                        store.sendAfterUndoWindow()
                    }
                }
        }
        // Neuer Stand vom Telefon, während die App nicht offen ist: damit
        // bekommt ihn auch die Komplikation.
        .backgroundTask(.watchConnectivity) {
            await store.receivePendingContent()
            await store.flush()
        }
    }
}
