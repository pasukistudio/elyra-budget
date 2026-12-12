import SwiftUI

struct TransactionRowView: View {
    let transaction: Transaction
    let currencyCode: String

    var body: some View {
        MoneyRow(
            symbol: transaction.budget?.iconName ?? transaction.type.systemImage,
            color: symbolColor,
            title: Text(transaction.title),
            subtitle: Text(subtitle),
            amount: Text(TransactionAmountText.signed(transaction.signedAmount, currencyCode: currencyCode)),
            amountColor: amountColor,
            note: transaction.receiptFilename == nil ? nil : receiptMark
        )
    }

    /// Budget and date; rounded up bookings add the original amount.
    private var subtitle: String {
        let isThisYear = Calendar.current.isDate(transaction.date, equalTo: .now, toGranularity: .year)
        let date = isThisYear
            ? transaction.date.formatted(.dateTime.day().month(.abbreviated))
            : transaction.date.formatted(.dateTime.day().month(.abbreviated).year())
        var lines = ["\(transaction.budget?.name ?? transaction.type.title) · \(date)"]
        if let original = transaction.roundUpOriginalAmount {
            let style = Decimal.FormatStyle.Currency(code: currencyCode)
            lines.append(
                "\(String(localized: "Original")) \(original.formatted(style)) · "
                    + "\((transaction.amount - original).formatted(style)) \(String(localized: "gespart"))"
            )
        }
        return lines.joined(separator: "\n")
    }

    private var receiptMark: Text {
        Text(Image(systemName: "paperclip"))
            .accessibilityLabel(Text("Beleg"))
    }

    private var symbolColor: Color {
        if let budget = transaction.budget {
            return Color(hexString: budget.iconColorHex)
        }
        return transaction.type == .expense ? .gray : amountColor
    }

    /// Expenses are neutral; red belongs to the budget status.
    private var amountColor: Color {
        switch transaction.type {
        case .expense: .primary
        case .income: DesignColor.income
        case .refund: DesignColor.refund
        }
    }
}

/// Amounts of the list with their sign, so that money coming in shows a plus.
enum TransactionAmountText {
    static func signed(_ amount: Decimal, currencyCode: String) -> String {
        amount.formatted(
            Decimal.FormatStyle.Currency(code: currencyCode)
                .sign(strategy: .always(showZero: false))
        )
    }
}
