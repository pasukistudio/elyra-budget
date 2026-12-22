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
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title).font(.headline)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirm, action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(16)
        }
        .frame(width: width, height: height)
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
