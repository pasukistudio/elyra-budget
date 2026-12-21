import Foundation
import Testing
@testable import ElyraBudget

@MainActor
struct MonthGridTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func aYearHasItsTwelveMonths() {
        let months = MonthGrid.months(of: 2027, calendar: calendar)
        #expect(months.map { calendar.component(.month, from: $0) } == Array(1...12))
        #expect(months.allSatisfy { calendar.component(.year, from: $0) == 2027 })
    }

    @Test func theCurrentMonthKeepsToday() {
        let now = date(2026, 12, 21)
        #expect(MonthGrid.selection(for: date(2026, 12, 1), now: now, calendar: calendar) == now)
        #expect(
            MonthGrid.selection(for: date(2027, 1, 15), now: now, calendar: calendar)
                == calendar.startOfDay(for: date(2027, 1, 1))
        )
    }

    @Test func theYearsReachTenEachWay() {
        #expect(MonthGrid.years(around: date(2026, 12, 21), calendar: calendar) == 2016...2036)
    }
}
