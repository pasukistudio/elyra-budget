import SwiftUI
import WidgetKit

struct BudgetEntry: TimelineEntry {
    let date: Date
    let content: WatchComplicationContent
}

struct BudgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BudgetEntry {
        currentEntry(for: BudgetAreaIntent())
    }

    /// Auch in der Auswahl nur der eigene Stand oder der Hinweis: Ein
    /// Beispielbetrag sähe aus wie das eigene Budget.
    func snapshot(for configuration: BudgetAreaIntent, in context: Context) async -> BudgetEntry {
        currentEntry(for: configuration)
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
        // Erst die Uhr-App holt den Stand beim iPhone, die Complication nicht.
        case .empty: hint(symbol: "applewatch", text: "Uhr-App öffnen", shortText: "Öffnen")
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

    /// `shortText` steht im Kreis, wo der ganze Satz nicht hineinpasst.
    @ViewBuilder
    private func hint(symbol: String, text: LocalizedStringKey, shortText: LocalizedStringKey? = nil) -> some View {
        switch family {
        case .accessoryInline:
            Text(text)
        case .accessoryRectangular:
            Label(text, systemImage: symbol)
        case .accessoryCorner:
            // Der Satz läuft am Rand entlang, in der Ecke bleibt das Zeichen.
            Image(systemName: symbol)
                .font(.title3)
                .widgetLabel { Text(text) }
        default:
            VStack(spacing: 1) {
                Image(systemName: symbol)
                Text(shortText ?? text)
                    .font(.caption2)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
        }
    }
}
