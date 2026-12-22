import Charts
import SwiftUI

struct MacMonthTotal: Identifiable {
    let month: Date
    let income: Decimal
    let spent: Decimal
    var id: Date { month }

    /// Letzter Monat im Verlauf: Ein angeklickter Monat bleibt an seiner Stelle,
    /// solange er zu den sechs Monaten bis heute gehört.
    static func historyEnd(showing month: Date, today: Date = .now) -> Date {
        let calendar = Calendar.current
        let current = calendar.dateInterval(of: .month, for: today)?.start ?? today
        let first = calendar.date(byAdding: .month, value: -5, to: current) ?? current
        return month >= first && month < current ? current : month
    }

    /// Einnahmen und Ausgaben der letzten sechs Monate bis `end`.
    static func history(_ transactions: [Transaction], endingAt end: Date) -> [MacMonthTotal] {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .month, for: end)?.start ?? end
        return (0..<6).reversed().map { offset in
            let month = calendar.date(byAdding: .month, value: -offset, to: start) ?? start
            let own = transactions.filter { $0.date.isInSameMonth(as: month, calendar: calendar) }
            return MacMonthTotal(
                month: month,
                income: own.filter { $0.type == .income }.reduce(0) { $0 + $1.signedAmount },
                spent: own.reduce(0) { $0 + $1.effectiveBudgetImpact }
            )
        }
    }
}

/// Verlauf zum Überfahren; ein Klick zeigt den Monat. Eigene Ansicht, damit
/// die Maus nicht die ganze Übersicht neu rechnet.
struct MacHistoryChart: View {
    let totals: [MacMonthTotal]
    let currency: String
    let selected: Date
    let select: (Date) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: Date?
    @State private var grown = false

    private var shown: MacMonthTotal? {
        totals.first { $0.month == focus } ?? totals.last
    }

    /// Hervorgehoben ist der Monat unter der Maus, sonst der gezeigte.
    private var focus: Date? {
        hovered ?? totals.first { $0.month.isInSameMonth(as: selected, calendar: .current) }?.month
    }

    private func number(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }

    /// Fest, damit die Achse beim Wachsen der Balken stehen bleibt.
    private var domain: ClosedRange<Double> {
        let values = totals.flatMap { [number($0.income), number($0.spent)] }
        let low = min(0, values.min() ?? 0)
        let high = max(1, values.max() ?? 0)
        return low...(high * 1.05)
    }

    var body: some View {
        let factor: Double = grown || reduceMotion ? 1 : 0
        let income = String(localized: "Einnahmen")
        let spent = String(localized: "Ausgaben")
        VStack(alignment: .leading, spacing: 10) {
            if let shown {
                HStack(spacing: 14) {
                    Text(shown.month.formatted(.dateTime.month(.wide).year()))
                        .fontWeight(.medium)
                    Spacer(minLength: 0)
                    legend(DesignColor.ok, income, shown.income)
                    legend(Color.secondary, spent, shown.spent)
                }
                .font(.callout)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            Chart(totals) { item in
                ForEach([(income, item.income), (spent, item.spent)], id: \.0) { kind, amount in
                    BarMark(
                        x: .value("Monat", item.month, unit: .month),
                        y: .value("Betrag", number(amount) * factor)
                    )
                    .foregroundStyle(by: .value("Art", kind))
                    .position(by: .value("Art", kind))
                    .cornerRadius(4)
                    .opacity(focus == nil || focus == item.month ? 1 : 0.45)
                    .accessibilityValue(money(amount, currency))
                }
            }
            .chartForegroundStyleScale([income: DesignColor.ok, spent: Color.secondary.opacity(0.6)])
            .chartLegend(.hidden)
            .chartYScale(domain: domain)
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(.rect)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point): hovered = month(at: point, proxy, geometry)
                            case .ended: hovered = nil
                            }
                        }
                        .onTapGesture { point in
                            if let month = month(at: point, proxy, geometry) { select(month) }
                        }
                }
            }
            .frame(minHeight: 150)
            .accessibilityHint("Klicken, um den Monat zu zeigen")
        }
        .macMotion(factor, .smooth(duration: 0.6))
        .macMotion(totals.map(\.month))
        .macMotion(focus, .easeOut(duration: 0.15))
        .onAppear { grown = true }
    }

    private func month(at point: CGPoint, _ proxy: ChartProxy, _ geometry: GeometryProxy) -> Date? {
        guard let frame = proxy.plotFrame,
              let date: Date = proxy.value(atX: point.x - geometry[frame].origin.x) else { return nil }
        return totals.first { $0.month.isInSameMonth(as: date, calendar: .current) }?.month
    }

    private func legend(_ color: Color, _ title: String, _ value: Decimal) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).foregroundStyle(.secondary)
            MacRollingAmount(value: value, currency: currency)
        }
    }
}
