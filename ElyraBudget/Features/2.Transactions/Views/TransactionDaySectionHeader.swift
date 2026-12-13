import SwiftUI

struct TransactionDaySectionHeader: View {
    let date: Date
    let total: Decimal
    let currencyCode: String
    /// The day is chosen and named above the list: the number of bookings
    /// takes the place of the date.
    var count: Int? = nil

    var body: some View {
        SectionTitle(
            title: count.map { Text("\($0) Buchungen") } ?? Text(Self.title(for: date)),
            trailing: Text(TransactionAmountText.signed(total, currencyCode: currencyCode))
        )
        .foregroundStyle(.primary)
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
    }

    /// The year only appears for other years; a search spans several.
    static func title(for date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "Heute")
        }

        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "Gestern")
        }

        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.wide)
        return calendar.isDate(date, equalTo: now, toGranularity: .year)
            ? date.formatted(style)
            : date.formatted(style.year())
    }
}
