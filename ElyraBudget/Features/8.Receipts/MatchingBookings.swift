import SwiftData
import SwiftUI

/// Bookings that may already be the purchase on a shared receipt, for example
/// one from Apple Pay.
enum MatchingBookings {
    /// Expenses with this amount at most three days away, the nearest first.
    static func find(
        amount: Decimal,
        date: Date,
        currencyCode: String,
        in transactions: [Transaction],
        calendar: Calendar = .current
    ) -> [Transaction] {
        let day = calendar.startOfDay(for: date)
        func distance(_ other: Date) -> Int {
            abs(calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: other)).day ?? .max)
        }
        return transactions
            .filter { transaction in
                guard transaction.type == .expense,
                      // Round-up keeps the amount that was paid on the side.
                      (transaction.roundUpOriginalAmount ?? transaction.amount) == amount,
                      let group = transaction.effectiveGroup,
                      !group.isArchived,
                      group.currencyRawValue == currencyCode else { return false }
                return distance(transaction.date) <= 3
            }
            .sorted { distance($0.date) < distance($1.date) }
    }
}

struct MatchingBookingsCard<Background: View>: View {
    let amount: Decimal
    let date: Date
    let currencyCode: String
    /// Missing while there is no receipt to attach.
    let attach: ((Transaction) -> Void)?
    let cardBackground: Background

    @Query(sort: \Transaction.date, order: .reverse) private var transactions: [Transaction]

    var body: some View {
        let matches = MatchingBookings.find(
            amount: amount, date: date, currencyCode: currencyCode, in: transactions
        )
        if !matches.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("Schon gebucht?", systemImage: "doc.on.doc")
                    .font(.headline)
                ForEach(matches.prefix(3)) { match in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "\(match.title) · \(match.date.formatted(date: .abbreviated, time: .omitted))")
                        Text(verbatim: match.effectiveGroup?.name ?? "")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if match.receiptFilename != nil || match.receiptData != nil {
                            Text("Hat schon einen Beleg.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else if let attach {
                            Button("Beleg dort anhängen") { attach(match) }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("attach-to-booking")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }
}
