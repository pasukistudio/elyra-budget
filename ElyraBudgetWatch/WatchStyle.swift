import SwiftUI
import WatchKit

// Farben, Texte und Bausteine der Uhr. Grün, Orange und Rot stehen nur für den
// Status, die Akzentfarbe nur für Bedienung, Budgetfarben nur auf der Kachel.

extension WatchSnapshot.Status {
    var color: Color {
        switch self {
        case .noLimit: .secondary
        case .green: .green
        case .orange: .orange
        case .warning, .exhausted, .exceeded: .red
        }
    }

    var symbol: String {
        switch self {
        case .noLimit: "infinity"
        case .green: "checkmark.circle.fill"
        case .orange, .warning: "exclamationmark.circle.fill"
        case .exhausted, .exceeded: "exclamationmark.triangle.fill"
        }
    }

    /// Wie die Statuszeile der Übersicht am iPhone.
    var title: String {
        switch self {
        case .noLimit: String(localized: "Kein Monatsbudget")
        case .green: String(localized: "Im grünen Bereich")
        case .orange, .warning: String(localized: "Achte auf dein Budget")
        case .exhausted: String(localized: "Budget ausgeschöpft")
        case .exceeded: String(localized: "Budget überschritten")
        }
    }
}

enum WatchLayout {
    /// Small watches (40 mm and below): tighter spacing, smaller notices.
    static var isCompact: Bool {
        WKInterfaceDevice.current().screenBounds.height < 215
    }
}

enum WatchText {
    /// Hinweise etwas kleiner auf kleinen Uhren, damit der Ring sichtbar bleibt.
    static var noticeSize: CGFloat {
        WatchLayout.isCompact ? 11 : 13
    }

    static func money(_ amount: Decimal, _ currencyCode: String) -> String {
        amount.formatted(.currency(code: currencyCode))
    }

    /// „12,00 € frei“, „7,50 € drüber“ oder ohne Limit „49,90 € ausgegeben“.
    static func standing(limit: Decimal, spent: Decimal, remaining: Decimal, currencyCode: String) -> String {
        if limit <= 0 {
            return String(localized: "\(money(spent, currencyCode)) ausgegeben")
        }
        if remaining < 0 {
            return String(localized: "\(money(-remaining, currencyCode)) drüber")
        }
        return String(localized: "\(money(remaining, currencyCode)) frei")
    }

    static func month(of date: Date) -> String {
        date.formatted(.dateTime.month(.wide))
    }

    static func day(of date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// Symbol auf farbiger Kachel, wie in den Listen am iPhone.
struct IconTile: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Balken für den verbrauchten Anteil, in der Statusfarbe.
struct UsageBar: View {
    let share: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.25))
                Capsule()
                    .fill(color)
                    .frame(width: max(geometry.size.width * min(max(share, 0), 1), share > 0 ? 5 : 0))
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

struct CardBackground: ViewModifier {
    var color = Color(white: 0.11)

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

extension View {
    func card(_ color: Color = Color(white: 0.11)) -> some View {
        modifier(CardBackground(color: color))
    }
}

extension Color {
    init(watchHex hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: digits).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

extension Decimal {
    var asDouble: Double { NSDecimalNumber(decimal: self).doubleValue }
}
