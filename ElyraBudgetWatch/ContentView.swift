import SwiftUI

struct ContentView: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        if store.needsAppUpdate {
            MessageView(
                symbol: "arrow.down.circle",
                title: "Uhr-App veraltet",
                text: "Aktualisiere Elyra Budget auf der Uhr."
            )
        } else if let snapshot = store.displayed {
            if snapshot.hasPro {
                OverviewView(snapshot: snapshot)
            } else {
                MessageView(
                    symbol: "lock.fill",
                    title: "Mit Elyra Budget Pro",
                    text: "Schalte Pro am iPhone frei, dann siehst du dein Budget hier."
                )
            }
        } else {
            MessageView(
                symbol: "iphone",
                title: "Elyra Budget",
                text: "Öffne die App auf dem iPhone, dann erscheint dein Budget hier."
            )
        }
    }
}

struct MessageView: View {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.title)
                    .foregroundStyle(.tint)
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}
