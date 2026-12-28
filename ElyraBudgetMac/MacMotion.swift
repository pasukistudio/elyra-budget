import SwiftUI

/// Alle Bewegungen an einer Stelle, damit „Bewegung reduzieren“ überall gilt.
private struct MacMotion<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Value
    let animation: Animation

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

/// Nimmt auch den Animationen aus Abfragen die Bewegung.
private struct MacReducedMotion: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transaction { if reduceMotion { $0.animation = nil } }
    }
}

extension View {
    func macMotion<Value: Equatable>(_ value: Value, _ animation: Animation = .smooth(duration: 0.4)) -> some View {
        modifier(MacMotion(value: value, animation: animation))
    }

    func macRespectsReducedMotion() -> some View {
        modifier(MacReducedMotion())
    }
}

/// Betrag, dessen Ziffern beim Ändern rollen.
struct MacRollingAmount: View {
    let value: Decimal
    let currency: String

    var body: some View {
        let number = NSDecimalNumber(decimal: value).doubleValue
        Text(money(value, currency))
            .monospacedDigit()
            .contentTransition(.numericText(value: number))
            .macMotion(value)
    }
}

/// Zeilen, die unter der Maus und beim Klick antworten.
struct MacRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .contentShape(.rect)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Color.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.06 : 0),
                    in: .rect(cornerRadius: 8)
                )
                .padding(.horizontal, -8)
                .padding(.vertical, -5)
                .onHover { hovering = $0 }
                .macMotion(hovering, .easeOut(duration: 0.12))
        }
    }
}

/// Ring mit dem verbrauchten Anteil; füllt sich beim Erscheinen.
struct MacRing: View {
    let share: Double
    let color: Color
    var lineWidth: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        let shown = appeared || reduceMotion ? min(max(share, 0), 1) : 0
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: shown)
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(share, format: .percent.precision(.fractionLength(0)))
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText(value: share))
        }
        .padding(lineWidth / 2)
        .macMotion(shown, .smooth(duration: 0.8))
        .onAppear { appeared = true }
        .accessibilityElement()
        .accessibilityLabel("Verbraucht")
        .accessibilityValue(Text(share, format: .percent.precision(.fractionLength(0))))
    }
}
