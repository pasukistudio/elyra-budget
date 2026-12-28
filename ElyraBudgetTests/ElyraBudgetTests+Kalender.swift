import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func calendar(_ identifier: Calendar.Identifier) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private var firstOfNovember: Date {
        calendar(.gregorian).date(from: DateComponents(year: 2026, month: 11, day: 1))!
    }

    @Test(arguments: [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura, .hebrew])
    func occurrenceKeysAreGregorianOnEveryDevice(identifier: Calendar.Identifier) {
        let id = UUID()
        let other = calendar(identifier)
        #expect(SkippedOccurrences.key(for: firstOfNovember, calendar: other) == "2026-11-01")
        #expect(OccurrenceDay.marker(id: id, date: firstOfNovember, calendar: other)
            == OccurrenceDay.marker(id: id, date: firstOfNovember, calendar: calendar(.gregorian)))
        #expect(OccurrenceDay.start(of: firstOfNovember, calendar: other) == firstOfNovember)
        #expect(SkippedOccurrences.contains(firstOfNovember, in: "2026-11-01", calendar: other))
        #expect(BudgetPauses.monthNumber(of: firstOfNovember, calendar: other) == 2026 * 12 + 10)
    }

    /// Keys an earlier version wrote on a Buddhist device still count, there
    /// and on a Gregorian one.
    @Test(arguments: [Calendar.Identifier.buddhist, .gregorian])
    func earlierBuddhistKeysAreStillRecognized(identifier: Calendar.Identifier) {
        let device = calendar(identifier)
        #expect(SkippedOccurrences.contains(firstOfNovember, in: "2569-11-01", calendar: device))
        #expect(SkippedOccurrences.removing(firstOfNovember, from: "2569-11-01", calendar: device).isEmpty)
        let paused = "\(2569 * 12 + 10):\(2569 * 12 + 11)"
        #expect(BudgetPauses.contains(monthStart: firstOfNovember, in: paused, calendar: device))
        let later = device.date(byAdding: .month, value: 1, to: firstOfNovember)!
        #expect(!BudgetPauses.contains(monthStart: later, in: paused, calendar: device))
    }
}
