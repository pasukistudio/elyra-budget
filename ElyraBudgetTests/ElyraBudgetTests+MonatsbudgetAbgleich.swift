import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// A month value is kept at noon UTC on the first. The server accepts only
    /// the first of a month, in every zone.
    @Test func monthValueGoesToTheServerOnTheFirstInEveryZone() throws {
        let stored = try #require(AllocationMonthKey.canonicalMonthStart(for: "2026-12"))
        for identifier in [
            "Europe/Berlin", "Europe/London", "UTC", "America/New_York",
            "America/Los_Angeles", "Asia/Tokyo", "Asia/Kolkata", "Pacific/Auckland"
        ] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: identifier))
            #expect(
                SyncFormat.monthStart(stored, calendar: calendar) == .string("2026-12-01"),
                "zone \(identifier)"
            )
        }
    }

    @Test func monthValueKeepsItsMonthAtTheEdgesOfTheYear() throws {
        for (key, expected) in [("2026-01", "2026-01-01"), ("2026-12", "2026-12-01"), ("2027-02", "2027-02-01")] {
            let stored = try #require(AllocationMonthKey.canonicalMonthStart(for: key))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: "Pacific/Auckland"))
            #expect(SyncFormat.monthStart(stored, calendar: calendar) == .string(expected))
        }
    }
}
