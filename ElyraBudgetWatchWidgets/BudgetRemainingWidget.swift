import SwiftUI
import WidgetKit

struct BudgetEntry: TimelineEntry {
    let date: Date
    let content: WatchComplicationContent
}

/// Gemeinsames beider Komplikationen: welcher Stand, welches Beispiel.
private enum BudgetEntries {
    static func current(areaID: UUID? = nil) -> BudgetEntry {
        BudgetEntry(date: Date(), content: WatchComplicationContent(
            snapshot: WatchSharedStore().load(), areaID: areaID
        ))
    }

    /// In der Auswahl die eigenen Zahlen zeigen, damit sich die Bereiche
    /// unterscheiden; ohne Stand ein Beispiel.
    static func preview(areaID: UUID? = nil) -> BudgetEntry {
        let entry = current(areaID: areaID)
        return entry.content.state == .budget ? entry : sample
    }

    static var sample: BudgetEntry {
        BudgetEntry(date: Date(), content: WatchComplicationContent(snapshot: WatchSnapshot(
            generatedAt: Date(), currencyCode: "EUR", hasPro: true, areaName: "Haushalt",
            limit: 2600, spent: 1406.35, remaining: 1193.65, status: .green
        )))
    }

    /// Die Uhr-App stößt die Aktualisierung an, sobald ein neuer Stand vom
    /// Telefon kommt. Zur Sicherheit fragt das System nach einer Stunde noch einmal.
    static func timeline(_ entry: BudgetEntry) -> Timeline<BudgetEntry> {
        Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(3600)))
    }
}

/// Folgt dem Bereich der Uhr-App.
struct BudgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> BudgetEntry {
        BudgetEntries.sample
    }

    func getSnapshot(in context: Context, completion: @escaping (BudgetEntry) -> Void) {
        completion(context.isPreview ? BudgetEntries.preview() : BudgetEntries.current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BudgetEntry>) -> Void) {
        completion(BudgetEntries.timeline(BudgetEntries.current()))
    }
}

/// Zeigt fest einen Bereich.
struct BudgetAreaProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BudgetEntry {
        BudgetEntries.sample
    }

    func snapshot(for configuration: BudgetAreaIntent, in context: Context) async -> BudgetEntry {
        context.isPreview
            ? BudgetEntries.preview(areaID: configuration.area?.id)
            : BudgetEntries.current(areaID: configuration.area?.id)
    }

    func timeline(for configuration: BudgetAreaIntent, in context: Context) async -> Timeline<BudgetEntry> {
        BudgetEntries.timeline(BudgetEntries.current(areaID: configuration.area?.id))
    }

    /// Ein Eintrag je Bereich in der Auswahl der Komplikation.
    func recommendations() -> [AppIntentRecommendation<BudgetAreaIntent>] {
        BudgetAreaQuery.areas().map { area in
            AppIntentRecommendation(intent: BudgetAreaIntent(area: area), description: area.name)
        }
    }
}

struct BudgetRemainingWidget: Widget {
    var body: some WidgetConfiguration {
        // `kind` und Art der Konfiguration bleiben, wie sie sind: sonst
        // nimmt das System schon platzierte Komplikationen vom Zifferblatt.
        StaticConfiguration(kind: "BudgetRemaining", provider: BudgetProvider()) { entry in
            BudgetComplicationView(content: entry.content)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Wie in der Uhr-App")
        .description("Zeigt, wie viel von deinem Monatsbudget übrig ist.")
        .supportedFamilies(BudgetComplicationView.families)
    }
}

struct BudgetAreaWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "BudgetRemainingArea", intent: BudgetAreaIntent.self, provider: BudgetAreaProvider()
        ) { entry in
            BudgetComplicationView(content: entry.content)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Fester Bereich")
        .description("Zeigt den Rest im Monat für einen bestimmten Bereich.")
        .supportedFamilies(BudgetComplicationView.families)
    }
}

struct BudgetComplicationView: View {
    static let families: [WidgetFamily] = [
        .accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner
    ]

    @Environment(\.widgetFamily) private var family
    let content: WatchComplicationContent

    private var tint: Color {
        switch content.status {
        case .noLimit: .primary
        case .green: .green
        case .orange: .orange
        case .warning, .exhausted, .exceeded: .red
        }
    }

    /// Für den Ring: ganze Euro ohne Tausenderpunkt, erst ab 10.000 verkürzt.
    private var compactAmount: String {
        if abs(content.remainingDouble) >= 10_000 {
            return content.remainingDouble.formatted(
                .currency(code: content.currencyCode).notation(.compactName).precision(.significantDigits(1...3))
            )
        }
        return content.remainingDouble.formatted(
            .currency(code: content.currencyCode).precision(.fractionLength(0)).grouping(.never)
        )
    }

    private var fullAmount: String {
        content.remainingDouble.formatted(
            .currency(code: content.currencyCode).precision(.fractionLength(0))
        )
    }

    var body: some View {
        switch content.state {
        case .budget: budget
        case .locked: hint(symbol: "lock.fill", text: "Mit Pro")
        case .empty: hint(symbol: "iphone", text: "iPhone öffnen")
        }
    }

    @ViewBuilder
    private var budget: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(content.areaName ?? "Elyra Budget")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(fullAmount)
                    .font(.title3.bold())
                    .foregroundStyle(tint)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if content.hasLimit {
                    ProgressView(value: content.usedFraction).tint(tint)
                }
            }
        case .accessoryInline:
            Text("\(fullAmount) übrig")
        case .accessoryCorner:
            Text(compactAmount)
                .widgetLabel {
                    if content.hasLimit {
                        ProgressView(value: content.usedFraction).tint(tint)
                    } else {
                        Text("übrig im Monat")
                    }
                }
        default:
            Gauge(value: content.hasLimit ? 1 - content.usedFraction : 1) {
                Text("übrig")
            } currentValueLabel: {
                Text(compactAmount)
                    .minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(tint)
        }
    }

    @ViewBuilder
    private func hint(symbol: String, text: LocalizedStringKey) -> some View {
        switch family {
        case .accessoryInline:
            Text(text)
        case .accessoryRectangular:
            Label(text, systemImage: symbol)
        default:
            VStack {
                Image(systemName: symbol)
                Text(text).font(.caption2).minimumScaleFactor(0.5)
            }
        }
    }
}
