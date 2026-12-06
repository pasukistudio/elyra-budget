import SwiftUI

@main
struct ElyraBudgetWatchApp: App {
    @State private var store = WatchStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .task { store.start() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.requestRefresh()
                        store.flush()
                    }
                }
        }
    }
}
