import SwiftUI

/// A booking on the page of its budget, so the second line has the date
/// instead of the budget.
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
        let isThisYear = Calendar.current.isDate(transaction.date, equalTo: .now, toGranularity: .year)
        var first = isThisYear
            ? transaction.date.formatted(.dateTime.day().month(.abbreviated))
            : transaction.date.formatted(.dateTime.day().month(.abbreviated).year())
        if transaction.type != .expense {
            first = "\(transaction.type.title) · \(first)"
        }
        guard let original = transaction.roundUpOriginalAmount else { return first }
        let style = Decimal.FormatStyle.Currency(code: currencyCode)
        return "\(first)\n\(String(localized: "Original")) \(original.formatted(style)) · "
            + "\((transaction.amount - original).formatted(style)) \(String(localized: "gespart"))"
    }

    private var amountColor: Color {
        switch transaction.type {
        case .expense: .primary
        case .income: DesignColor.income
        case .refund: DesignColor.refund
        }
    }
}
