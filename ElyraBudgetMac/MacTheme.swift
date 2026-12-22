import AppKit
import SwiftUI

/// Das Markengrün der iOS-App, heller im Dunkelmodus.
enum BrandColor {
    static let lightHex = "#1D5C43"
}

/// Ampelfarben wie auf iOS.
enum DesignColor {
    static let ok = Color(nsColor: .systemGreen)
    static let warn = Color(nsColor: .systemOrange)
    static let over = Color(nsColor: .systemRed)
}

extension EnvironmentValues {
    /// Währung des gezeigten Bereichs.
    @Entry var areaCurrency: String = "EUR"
}

func money(_ value: Decimal, _ code: String) -> String {
    value.formatted(.currency(code: code))
}

/// Ruhige Karte für Übersicht und Detailspalten.
struct MacCard<Content: View>: View {
    var title: LocalizedStringKey?
    var fills = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title).font(.headline)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(.separator.opacity(0.6))
        }
    }
}

/// Symbol in einem farbigen Kreis, wie in den Listen auf iOS.
struct MacIcon: View {
    let symbol: String
    let hex: String
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(hexString: hex).gradient, in: .circle)
            .accessibilityHidden(true)
    }
}

/// Kopf und Fuß aller Eingabeblätter.
struct MacSheetFrame<Content: View>: View {
    let title: LocalizedStringKey
    var width: CGFloat = 460
    var height: CGFloat?
    var confirm: LocalizedStringKey = "Sichern"
    let canSave: Bool
    /// Was noch fehlt, neben den Knöpfen.
    var hint: String?
    let save: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 16)
            Form { content }
                .formStyle(.grouped)
            Divider()
            HStack {
                if let hint {
                    Text(hint).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirm, action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(16)
        }
        // Nie höher als das kleinste Fenster.
        .frame(width: width, height: height.map { min($0, 560) })
    }
}

/// Monatsrechnung wie im Monatsstreifen auf iOS (dort Teil der Ansicht).
nonisolated enum MonthStripWindow {
    static func start(of date: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    static func month(_ offset: Int, from date: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        calendar.date(byAdding: .month, value: offset, to: date) ?? date
    }
}

/// Betragsfeld mit Währung.
struct MacAmountField: View {
    @Environment(\.areaCurrency) private var currency
    let title: LocalizedStringKey
    @Binding var text: String
    var prompt: LocalizedStringKey?

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, text: $text, prompt: prompt.map { Text($0) } ?? Text(MacAmount.text(0)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                Text(AppCurrency(rawValue: currency)?.symbol ?? currency)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Fortschrittsbalken, der auch in einer ausgewählten Zeile lesbar bleibt.
struct MacBar: View {
    @Environment(\.backgroundProminence) private var prominence
    let value: Double
    let color: Color

    var body: some View {
        let selected = prominence == .increased
        Capsule()
            .fill(selected ? Color.white.opacity(0.3) : Color.primary.opacity(0.1))
            .overlay(alignment: .leading) {
                if value > 0 {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(selected ? Color.white : color)
                            .frame(width: max(6, proxy.size.width * min(value, 1)))
                    }
                }
            }
            .frame(height: 6)
    }
}

/// Detailspalte, die sich in der Breite ziehen und ausblenden lässt.
struct MacInspector<Detail: View>: ViewModifier {
    @Environment(MacModel.self) private var model
    @ViewBuilder let detail: Detail

    func body(content: Content) -> some View {
        @Bindable var model = model
        content.inspector(isPresented: $model.showsInspector) {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .inspectorColumnWidth(min: 260, ideal: 320, max: 420)
                .toolbar {
                    Spacer()
                    Button("Details", systemImage: "sidebar.trailing") { model.showsInspector.toggle() }
                        .help("Details")
                }
        }
    }
}
