import SwiftUI

/// The big amount field of every editor: right aligned, with the symbol of
/// the area's currency on the side the language puts it.
struct AmountEditorField: View {
    enum Style {
        /// The big field of the booking and fixed cost editors.
        case large
        /// A form row next to its title, in the size of the text.
        case row
    }

    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(\.locale) private var locale
    @Binding var amount: Decimal?
    private let focusOnAppear: Bool
    private let label: LocalizedStringResource
    private let style: Style
    private let placeholder: String?

    @State private var amountText: String
    @State private var resetToken = 0
    /// A form makes the row again after scrolling; the field asks only once.
    @State private var hasAskedForFocus = false
    /// Grows with the text size.
    @ScaledMetric(relativeTo: .largeTitle) private var baseSize = 34.0
    @ScaledMetric(relativeTo: .body) private var rowSize = 17.0

    init(
        amount: Binding<Decimal?>,
        focusOnAppear: Bool = false,
        label: LocalizedStringResource = "Betrag",
        style: Style = .large,
        placeholder: String? = nil
    ) {
        self.style = style
        self.placeholder = placeholder
        _amount = amount
        self.focusOnAppear = focusOnAppear
        self.label = label
        _amountText = State(initialValue: amount.wrappedValue.map {
            Self.formattedAmount($0, separator: Locale.current.decimalSeparator ?? ".")
        } ?? "")
    }

    var body: some View {
        // The UIKit field has no text baseline to line up with.
        HStack(alignment: .center, spacing: 8) {
            if symbolStyle.leads {
                Spacer(minLength: 0)
                symbolView
                input.frame(width: inputWidth)
            } else {
                // The field takes the whole row, so a tap anywhere opens it.
                input.frame(maxWidth: .infinity)
                symbolView
            }
        }
        .frame(minHeight: style == .row ? 44 : 56)
        .contentShape(Rectangle())
        .amountLimit($amount)
    }

    private var input: some View {
        CurrencyAmountTextField(
            text: $amountText,
            fontSize: fontSize,
            isBold: style == .large,
            placeholder: placeholder,
            allowsEmpty: style == .row,
            resetToken: resetToken,
            decimalSeparator: decimalSeparator,
            focusOnAppear: focusOnAppear && !hasAskedForFocus,
            accessibilityText: String(localized: label)
        )
        .onAppear { hasAskedForFocus = true }
        .onChange(of: amountText) { _, newValue in
            amount = Self.parsed(newValue, separator: decimalSeparator)
        }
        .onChange(of: amount) { _, newValue in
            // What the text already says needs no rewriting while it is typed.
            guard newValue != Self.parsed(amountText, separator: decimalSeparator) else { return }
            resetToken += 1
            amountText = newValue.map {
                Self.formattedAmount($0, separator: decimalSeparator)
            } ?? ""
        }
    }

    private var symbolStyle: CurrencySymbolStyle {
        CurrencySymbolStyle(code: currencyCode, locale: locale)
    }

    private var symbolView: some View {
        Text(symbolStyle.text)
            .font(style == .row ? .body : .system(size: fontSize, weight: .bold))
            .foregroundStyle(.secondary)
    }

    private var decimalSeparator: String {
        locale.decimalSeparator ?? "."
    }

    /// Long amounts get smaller so that they stay on one line.
    private var fontSize: CGFloat {
        if style == .row { return rowSize }
        let digits = amountText.isEmpty ? 4 : amountText.filter(\.isNumber).count
        let largest = min(52, baseSize)
        return max(22, min(largest, largest - CGFloat(max(0, digits - 5)) * 5))
    }

    private var inputWidth: CGFloat {
        let preferred = CGFloat(max(amountText.count, 4)) * fontSize * 0.6 + 18
        return min(290, max(82, preferred))
    }

    private static func formattedAmount(_ amount: Decimal, separator: String) -> String {
        let parts = NSDecimalNumber(decimal: amount).stringValue
            .split(separator: ".", omittingEmptySubsequences: false)
        let integer = parts.first.map(String.init) ?? "0"
        let decimals = String(parts.dropFirst().first ?? "")
            .padding(toLength: 2, withPad: "0", startingAt: 0)
        return integer + separator + String(decimals.prefix(2))
    }

    private static func parsed(_ text: String, separator: String) -> Decimal? {
        Decimal(string: text.replacingOccurrences(of: separator, with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }
}
