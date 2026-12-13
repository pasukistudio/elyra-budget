import SwiftUI
import WidgetKit

struct BudgetEntry: TimelineEntry {
    let date: Date
    let content: WatchComplicationContent
}

struct BudgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BudgetEntry {
        entry(for: BudgetAreaIntent(), at: Date())
    }

    /// Auch in der Auswahl nur der eigene Stand oder der Hinweis: Ein
    /// Beispielbetrag sähe aus wie das eigene Budget.
    func snapshot(for configuration: BudgetAreaIntent, in context: Context) async -> BudgetEntry {
        entry(for: configuration, at: Date())
    }

    /// Die Uhr-App stößt die Aktualisierung an, sobald ein neuer Stand vom
    /// Telefon kommt. Ein zweiter Eintrag zum Monatsanfang sorgt dafür, dass
    /// nie der Vormonat als aktuell stehen bleibt.
    func timeline(for configuration: BudgetAreaIntent, in context: Context) async -> Timeline<BudgetEntry> {
        let now = Date()
        var entries = [entry(for: configuration, at: now)]
        if let month = Calendar.autoupdatingCurrent.dateInterval(of: .month, for: now) {
            entries.append(entry(for: configuration, at: month.end))
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(3600)))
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

    private func entry(for configuration: BudgetAreaIntent, at date: Date) -> BudgetEntry {
        let store = WatchSharedStore()
        return BudgetEntry(date: date, content: WatchComplicationContent(
            snapshot: store.load(), areaID: configuration.area?.id,
            pending: store.loadPending(), now: date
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

/// Überall gleich: Ring und Balken zeigen den Verbrauch, die Zahl den Rest.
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

    /// Ohne Limit gibt es keinen Rest, dann zählt, was ausgegeben ist.
    private var shownAmount: Double {
        content.hasLimit ? content.remainingDouble : content.spentDouble
    }

    /// Für Ring und Ecke: ganze Beträge ohne Tausenderpunkt, erst ab 10.000 verkürzt.
    private var compactAmount: String {
        if abs(shownAmount) >= 10_000 {
            return shownAmount.formatted(
                .currency(code: content.currencyCode).notation(.compactName).precision(.significantDigits(1...3))
            )
        }
        return shownAmount.formatted(
            .currency(code: content.currencyCode).precision(.fractionLength(0)).grouping(.never)
        )
    }

    private var exactAmount: String {
        shownAmount.formatted(.currency(code: content.currencyCode))
    }

    private var percent: String {
        content.usedFraction.formatted(.percent.precision(.fractionLength(0)))
    }

    private var area: String { content.areaName ?? "Elyra Budget" }

    /// „885 € frei“, „8 € drüber“ oder „120 € ausgegeben“.
    private var shortStanding: String {
        let amount = abs(shownAmount).formatted(
            .currency(code: content.currencyCode).precision(.fractionLength(0))
        )
        if !content.hasLimit { return String(localized: "\(amount) ausgegeben") }
        return content.remaining < 0
            ? String(localized: "\(amount) drüber") : String(localized: "\(amount) frei")
    }

    private var rectangularTitle: String {
        if !content.hasLimit { return String(localized: "\(area) · ausgegeben") }
        return content.remaining < 0
            ? String(localized: "\(area) · drüber") : String(localized: "\(area) · noch verfügbar")
    }

    var body: some View {
        switch content.state {
        case .budget: budget
        case .newMonth: newMonth
        case .locked: hint(symbol: "lock.fill", text: "Mit Pro")
        // Erst die Uhr-App holt den Stand beim iPhone, die Complication nicht.
        case .empty: hint(symbol: "applewatch", text: "Uhr-App öffnen", shortText: "Öffnen")
        }
    }

    @ViewBuilder
    private var budget: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: rectangularTitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(verbatim: content.hasLimit && content.remaining < 0
                     ? abs(shownAmount).formatted(.currency(code: content.currencyCode)) : exactAmount)
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(tint)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .widgetAccentable()
                if content.hasLimit {
                    HStack(spacing: 5) {
                        ProgressView(value: content.usedFraction)
                            .tint(tint)
                            .widgetAccentable()
                        Text(verbatim: percent)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        case .accessoryInline:
            Text(verbatim: "\(shortStanding) · \(area)")
        case .accessoryCorner:
            Text(verbatim: compactAmount)
                .font(.title2.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .widgetLabel {
                    if content.hasLimit {
                        ProgressView(value: content.usedFraction)
                            .tint(tint)
                    } else {
                        Text("ausgegeben")
                    }
                }
                .accessibilityLabel(Text(verbatim: "\(shortStanding), \(area)"))
        default:
            circular
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(shortStanding), \(area)"))
        }
    }

    @ViewBuilder
    private var circular: some View {
        if content.hasLimit {
            Gauge(value: content.usedFraction) {
                EmptyView()
            } currentValueLabel: {
                Text(verbatim: compactAmount)
                    .minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(tint)
            .widgetAccentable()
        } else {
            // Ohne Limit kein voller Ring: der liest sich wie „alles frei“.
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text(verbatim: compactAmount)
                        .font(.headline)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Text("ausg.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 3)
            }
        }
    }

    @ViewBuilder
    private var newMonth: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("\(area) · Stand \((content.generatedAt ?? .distantPast).formatted(.dateTime.day().month(.abbreviated)))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("Neuer Monat")
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .widgetAccentable()
                Text("iPhone-App öffnen")
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        case .accessoryCorner:
            // Am Rand ist wenig Platz: nur, was zu tun ist.
            hint(symbol: "calendar", text: "iPhone öffnen")
        default:
            hint(symbol: "calendar", text: "Neuer Monat – iPhone öffnen", shortText: "iPhone")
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
