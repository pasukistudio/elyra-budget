import SwiftData
import SwiftUI

// Budgetstatus des Monats mit Ring.
extension OverviewView {
    func statusCard(_ summary: AnalyticsSummary) -> some View {
        let used = summary.spent
        let limit = monthlyLimit
        let status = monthlyStatus(used: used)

        return DesignCard {
            VStack(alignment: .leading, spacing: 16) {
                if limit > 0 {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                        : AnyLayout(HStackLayout(spacing: 16))
                    layout {
                        statusFigures(status: status, used: used, limit: limit)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        statusRing(status: status, used: used, limit: limit)
                    }
                } else {
                    statusFigures(status: status, used: used, limit: limit)
                    Text("Für diesen Bereich ist noch kein Monatsbudget festgelegt.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if selectedGroup != nil {
                        Button("Festlegen", systemImage: "pencil") {
                            showingSelectedGroupEditor = true
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Monatsbudget festlegen")
                    }
                }

                Divider()

                AdaptiveStack(spacing: 10) {
                    if limit > 0 {
                        limitValue(limit)
                        StatValue(title: Text("Ausgegeben"), value: money(used))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    StatValue(title: Text("Einnahmen"), value: money(summary.income), color: DesignColor.income)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    func money(_ value: Decimal) -> Text {
        Text(value, format: .currency(code: currencyCode))
    }

    private func statusFigures(status: MonthlyBudgetStatus, used: Decimal, limit: Decimal) -> some View {
        let available = limit - used
        let amount = limit <= 0 ? used : abs(available)
        let caption: LocalizedStringKey = if limit <= 0 {
            "ausgegeben in diesem Monat"
        } else if available < 0 {
            "über dem Monatsbudget"
        } else {
            "noch verfügbar"
        }

        return VStack(alignment: .leading, spacing: 4) {
            Label(statusTitle(status), systemImage: status.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(status == .noLimit ? Color.secondary : status.color.readable)
            money(amount)
                .font(.largeTitle.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if available > 0, limit > 0, let perDay = dayBudget(month: selectedDate).perRemainingDay() {
                Group {
                    if perDay > 0 {
                        Text("\(perDay.formatted(.currency(code: currencyCode))) je Resttag ohne Fixkosten")
                    } else {
                        Text("Nach den Fixkosten bleibt für die restlichen Tage nichts übrig")
                    }
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func statusRing(status: MonthlyBudgetStatus, used: Decimal, limit: Decimal) -> some View {
        // The ring is full at the limit; the number goes on.
        let share = max((used / limit).asDouble, 0)
        let percent = share.formatted(.percent.precision(.fractionLength(0)))

        return ProgressRing(progress: share, color: status.color, lineWidth: 12) {
            Text(percent)
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(width: min(ringSide, 170), height: min(ringSide, 170))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Verwendeter Anteil des Monatsbudgets")
        .accessibilityValue(percent)
    }

    /// The monthly budget; a tap changes it.
    @ViewBuilder
    private func limitValue(_ limit: Decimal) -> some View {
        if selectedGroup != nil {
            Button {
                showingSelectedGroupEditor = true
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label {
                        Text("Monatsbudget")
                    } icon: {
                        Image(systemName: "pencil")
                    }
                    .labelStyle(TrailingIconLabelStyle())
                    .font(.caption)
                    .foregroundStyle(accentColor.readable)
                    money(limit)
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Monatsbudget anpassen")
            .accessibilityValue(limit.formatted(.currency(code: currencyCode)))
        } else {
            StatValue(title: Text("Monatsbudget"), value: money(limit))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}

extension MonthlyBudgetStatus {
    /// The sign next to the status text, so it does not rest on colour alone.
    var symbol: String {
        switch self {
        case .noLimit: "minus.circle.fill"
        case .green: "checkmark.circle.fill"
        case .orange, .warning, .exhausted, .exceeded: "exclamationmark.triangle.fill"
        }
    }

    /// The text beside a budget in a row: grey while all is well, coloured
    /// only as a warning.
    var rowTextColor: Color {
        switch self {
        case .noLimit, .green: .secondary
        case .orange, .warning, .exhausted, .exceeded: color.readable
        }
    }
}
