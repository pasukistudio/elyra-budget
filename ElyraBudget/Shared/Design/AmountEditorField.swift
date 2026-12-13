import SwiftUI

/// The big amount field of every editor: right aligned, with the symbol of
/// the area's currency on the side the language puts it.
struct AmountEditorField: View {
    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(\.locale) private var locale
    @Binding var amount: Decimal?
    private let focusOnAppear: Bool
    private let label: LocalizedStringResource

    @State private var amountText: String
    /// Grows with the text size.
    @ScaledMetric(relativeTo: .largeTitle) private var baseSize = 34.0

    init(
        amount: Binding<Decimal?>,
        focusOnAppear: Bool = false,
        label: LocalizedStringResource = "Betrag"
    ) {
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
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .amountLimit($amount)
    }

    private var input: some View {
        CurrencyAmountTextField(
            text: $amountText,
            fontSize: fontSize,
            decimalSeparator: decimalSeparator,
            focusOnAppear: focusOnAppear,
            accessibilityText: String(localized: label)
        )
        .onChange(of: amountText) { _, newValue in
            amount = Decimal(string: newValue.replacingOccurrences(of: decimalSeparator, with: "."))
        }
        .onChange(of: amount) { _, newValue in
            guard !isEditingAmount else { return }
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
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(.secondary)
    }

    private var decimalSeparator: String {
        locale.decimalSeparator ?? "."
    }

    /// Long amounts get smaller so that they stay on one line.
    private var fontSize: CGFloat {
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

    private var isEditingAmount: Bool {
        let normalizedText = amountText.replacingOccurrences(of: decimalSeparator, with: ".")
        return normalizedText != (amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? "")
    }
}
