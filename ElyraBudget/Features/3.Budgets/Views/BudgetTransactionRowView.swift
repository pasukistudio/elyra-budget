import SwiftUI

/// A booking on the page of its budget.
struct BudgetTransactionRowView: View {
    let transaction: Transaction
    let budget: Budget
    let currencyCode: String

    var body: some View {
        MoneyRow(
            symbol: budget.iconName,
            color: Color(hexString: budget.iconColorHex),
            title: Text(transaction.title),
            subtitle: Text(subtitle),
            amount: Text(TransactionAmountText.signed(transaction.signedAmount, currencyCode: currencyCode)),
            amountColor: amountColor
        )
    }

    private var subtitle: String {
        let isThisYear = Calendar.current.isDate(transaction.localDate(), equalTo: .now, toGranularity: .year)
        var first = isThisYear
            ? transaction.localDate().formatted(.dateTime.day().month(.abbreviated))
            : transaction.localDate().formatted(.dateTime.day().month(.abbreviated).year())
        if transaction.type != .expense {
            first = "\(transaction.type.title) · \(first)"
        }
        first = "\(budget.name) · \(first)"
        guard let original = transaction.roundUpOriginalAmount else { return first }
        let style = Decimal.FormatStyle.Currency(code: currencyCode)
        let saved = (transaction.amount - original).formatted(style)
        return "\(first)\n" + String(localized: "Original \(original.formatted(style)) · \(saved) gespart")
    }

    private var amountColor: Color {
        switch transaction.type {
        case .expense: .primary
        case .income: DesignColor.income
        case .refund: DesignColor.refund
        }
    }
}
