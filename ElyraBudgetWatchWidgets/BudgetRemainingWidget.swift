import SwiftUI
import WidgetKit

struct BudgetEntry: TimelineEntry {
    let date: Date
    let content: WatchComplicationContent
}

struct BudgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BudgetEntry {
        Self.sample
    }

    func snapshot(for configuration: BudgetAreaIntent, in context: Context) async -> BudgetEntry {
        let entry = currentEntry(for: configuration)
        // In der Auswahl die eigenen Zahlen zeigen, damit sich die Bereiche
        // unterscheiden; ohne Stand ein Beispiel.
        if context.isPreview, entry.content.state != .budget {
            return Self.sample
        }
        return entry
    }

    /// Die Uhr-App stößt die Aktualisierung an, sobald ein neuer Stand vom
    /// Telefon kommt. Zur Sicherheit fragt das System nach einer Stunde noch einmal.
    func timeline(for configuration: BudgetAreaIntent, in context: Context) async -> Timeline<BudgetEntry> {
        let entry = currentEntry(for: configuration)
        return Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(3600)))
    }

    /// Die Einträge in der Auswahl der Komplikation: je Bereich einer.
    func recommendations() -> [AppIntentRecommendation<BudgetAreaIntent>] {
        let areas = BudgetAreaQuery.areas()
        // Ohne Eintrag fehlte die Komplikation in der Auswahl, solange noch
        // kein Stand vom Telefon da ist.
        guard !areas.isEmpty else {
            return [AppIntentRecommendation(intent: BudgetAreaIntent(), description: "Rest im Monat")]
        }
        return areas.map { area in
            AppIntentRecommendation(intent: BudgetAreaIntent(area: area), description: area.name)
        }
    }

    private func currentEntry(for configuration: BudgetAreaIntent) -> BudgetEntry {
        BudgetEntry(date: Date(), content: WatchComplicationContent(
            snapshot: WatchSharedStore().load(), areaID: configuration.area?.id
        ))
    }

    private static var sample: BudgetEntry {
        BudgetEntry(date: Date(), content: WatchComplicationContent(snapshot: WatchSnapshot(
            generatedAt: Date(), currencyCode: "EUR", hasPro: true, areaName: "Haushalt",
            limit: 2600, spent: 1406.35, remaining: 1193.65, status: .green
        )))
    }
}

struct BudgetRemainingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "BudgetRemaining", intent: BudgetAreaIntent.self, provider: BudgetProvider()
        ) { entry in
            BudgetComplicationView(content: entry.content)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Rest im Monat")
        .description("Zeigt, wie viel von deinem Monatsbudget übrig ist.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct BudgetComplicationView: View {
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
