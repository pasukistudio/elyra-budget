import SwiftUI
import WidgetKit

/// Komplikation „Ausgabe“: nur ein Plus, das die Betragseingabe öffnet.
struct QuickExpenseProvider: TimelineProvider {
    struct Entry: TimelineEntry {
        let date: Date
    }

    func placeholder(in context: Context) -> Entry { Entry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: Date())], policy: .never))
    }
}

struct QuickExpenseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuickExpense", provider: QuickExpenseProvider()) { _ in
            QuickExpenseView()
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Ausgabe")
        .description("Öffnet direkt die Eingabe einer Ausgabe.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

private struct QuickExpenseView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .accessoryCorner {
                Image(systemName: "plus")
                    .font(.title.weight(.semibold))
                    .widgetAccentable()
                    .widgetLabel { Text("Ausgabe") }
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "plus")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .widgetAccentable()
                }
            }
        }
        .accessibilityLabel("Ausgabe erfassen")
        .widgetURL(WatchLink.addExpense)
    }
}
