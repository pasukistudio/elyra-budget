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
                LockedView(snapshot: snapshot)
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

/// Ohne Pro nur der Hinweis. Was noch mit Pro erfasst wurde und nicht gebucht
/// ist, bleibt erreichbar, samt „Erneut senden“.
private struct LockedView: View {
    let snapshot: WatchSnapshot
    @Environment(WatchStore.self) private var store
    @State private var showingNotices = false

    var body: some View {
        MessageView(
            symbol: "lock.fill",
            title: "Mit Elyra Budget Pro",
            text: "Schalte Pro am iPhone frei, dann siehst du dein Budget hier."
        )
        .safeAreaInset(edge: .bottom) {
            TimelineView(.everyMinute) { context in
                if let notice = Notice(queue: store.queue, snapshot: snapshot, now: context.date) {
                    NoticeLine(notice: notice) { showingNotices = true }
                }
            }
        }
        .sheet(isPresented: $showingNotices) {
            NoticesView(snapshot: snapshot) { showingNotices = false }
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
