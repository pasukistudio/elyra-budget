import Foundation
import Testing
@testable import ElyraBudget

struct MonatsstreifenTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func showsTwoMonthsBeforeTheChosenOneAndOneAfterAcrossTheYear() {
        let months = MonthStripWindow.months(around: date(2027, 1, 31), calendar: calendar)
        let values = months.map { calendar.dateComponents([.year, .month, .day], from: $0) }
        #expect(values.map(\.month) == [11, 12, 1, 2])
        #expect(values.map(\.year) == [2026, 2026, 2027, 2027])
        #expect(values.allSatisfy { $0.day == 1 })
    }

    @Test func steppingKeepsTheDayAsFarAsTheMonthHasIt() {
        let stepped = MonthStripWindow.month(1, from: date(2026, 1, 31), calendar: calendar)
        #expect(calendar.dateComponents([.month, .day], from: stepped) == DateComponents(month: 2, day: 28))
    }
}
