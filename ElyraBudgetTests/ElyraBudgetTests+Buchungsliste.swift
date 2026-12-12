import Foundation
import Testing
@testable import ElyraBudget

@MainActor
struct BuchungslisteTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func booking(
        _ title: String,
        _ amount: Decimal,
        on date: Date,
        note: String = "",
        type: TransactionType = .expense,
        budget: Budget? = nil
    ) -> Transaction {
        Transaction(title: title, amount: amount, date: date, note: note, type: type, budget: budget)
    }

    private func titles(_ filter: TransactionListFilter, _ bookings: [Transaction]) -> [String] {
        filter.apply(to: bookings, calendar: calendar).map(\.title)
    }

    @Test func withoutSearchOnlyTheMonthAndDayCount() {
        let bookings = [
            booking("Bäckerei", 5, on: date(2026, 12, 10)),
            booking("Markt", 8, on: date(2026, 12, 11)),
            booking("Miete", 800, on: date(2026, 11, 10))
        ]
        #expect(titles(TransactionListFilter(month: date(2026, 12, 1)), bookings) == ["Bäckerei", "Markt"])
        let day = TransactionListFilter(month: date(2026, 12, 1), day: date(2026, 12, 11))
        #expect(titles(day, bookings) == ["Markt"])
    }

    @Test func searchSpansAllMonthsAndIgnoresCaseAccentsAndBlanks() {
        let bookings = [
            booking("Café Central", 5, on: date(2026, 12, 10)),
            booking("Kino", 8, on: date(2025, 3, 11), note: "danach ins cafe"),
            booking("Miete", 800, on: date(2026, 11, 10))
        ]
        // The day filter does not limit a search.
        let filter = TransactionListFilter(
            month: date(2026, 12, 1), day: date(2026, 12, 1), searchText: "CAFE"
        )
        #expect(filter.isSearching)
        #expect(titles(filter, bookings) == ["Café Central", "Kino"])
        #expect(titles(TransactionListFilter(month: date(2026, 12, 1), searchText: "cafécentral"), bookings) == ["Café Central"])
        #expect(!TransactionListFilter(month: date(2026, 12, 1), searchText: "  ").isSearching)
    }

    @Test func searchFindsBudgetNameAndType() {
        let budget = Budget(name: "Lebensmittel")
        let bookings = [
            booking("Einkauf", 5, on: date(2026, 1, 10), budget: budget),
            booking("Pfand", 2, on: date(2026, 2, 10), type: .refund)
        ]
        let month = date(2026, 12, 1)
        #expect(titles(TransactionListFilter(month: month, searchText: "lebens"), bookings) == ["Einkauf"])
        let refund = TransactionListFilter(month: month, searchText: TransactionType.refund.title)
        #expect(titles(refund, bookings) == ["Pfand"])
    }

    @Test func typeAndBudgetAlsoLimitASearch() {
        let budget = Budget(name: "Essen")
        let bookings = [
            booking("Pizza", 12, on: date(2026, 5, 1), budget: budget),
            booking("Pizza Rückgeld", 2, on: date(2026, 6, 1), type: .refund, budget: budget),
            booking("Pizza bar", 9, on: date(2026, 7, 1))
        ]
        var filter = TransactionListFilter(month: date(2026, 12, 1), searchText: "pizza")
        filter.budget = .withoutBudget
        #expect(titles(filter, bookings) == ["Pizza bar"])
        filter.budget = .budget(budget.id)
        #expect(titles(filter, bookings) == ["Pizza", "Pizza Rückgeld"])
        filter.type = .refund
        #expect(titles(filter, bookings) == ["Pizza Rückgeld"])
    }

    @Test func daysAreNewestFirstAndSumWhatCameInAndWentOut() {
        let groups = TransactionDayGroup.groups(
            of: [
                booking("früh", 10, on: date(2026, 12, 10, 8)),
                booking("spät", 4, on: date(2026, 12, 10, 20), type: .refund),
                booking("neuer", 3, on: date(2026, 12, 11))
            ],
            calendar: calendar
        )
        #expect(groups.map { $0.transactions.map(\.title) } == [["neuer"], ["spät", "früh"]])
        #expect(groups.map(\.total) == [-3, -6])
    }

    @Test func dayTitlesNameTodayYesterdayAndOtherYears() {
        let now = date(2026, 12, 12)
        let title = { TransactionDaySectionHeader.title(for: $0, now: now, calendar: self.calendar) }
        #expect(title(date(2026, 12, 12, 1)) == String(localized: "Heute"))
        #expect(title(date(2026, 12, 11, 23)) == String(localized: "Gestern"))
        #expect(!title(date(2026, 3, 4)).contains("2026"))
        #expect(title(date(2025, 3, 4)).contains("2025"))
    }

    @Test func amountsComingInShowAPlus() {
        #expect(TransactionAmountText.signed(Decimal(5), currencyCode: "EUR").contains("+"))
        #expect(!TransactionAmountText.signed(Decimal(0), currencyCode: "EUR").contains("+"))
    }
}
