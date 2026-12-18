import Foundation
import Testing
@testable import ElyraBudget

/// Month keys, stored month starts and sync values stay in their month in
/// every zone, including the extremes UTC+14 and UTC-12.
@MainActor
extension ElyraBudgetTests {
    private static let kalenderZonen = [
        "Pacific/Kiritimati", "Pacific/Auckland", "Asia/Tokyo", "Europe/Berlin",
        "UTC", "America/New_York", "Pacific/Honolulu", "Etc/GMT+12"
    ]

    private func kalender(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    private func kalenderDatum(_ identifier: String, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        kalender(identifier).date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @Test func monthKeyFollowsTheCalendarOfTheDevice() {
        // The same instant is a different month on devices in different zones;
        // the creator's zone decides once, see AllocationMonthKey.
        let instant = kalenderDatum("Europe/Berlin", 2026, 12, 31, 23, 30)
        #expect(AllocationMonthKey.monthKey(for: instant, calendar: kalender("Europe/Berlin")) == "2026-12")
        #expect(AllocationMonthKey.monthKey(for: instant, calendar: kalender("Asia/Tokyo")) == "2027-01")
        #expect(AllocationMonthKey.monthKey(for: instant, calendar: kalender("America/New_York")) == "2026-12")
    }

    @Test func monthKeyAtTheEdgesOfAMonthInEveryZone() {
        for identifier in Self.kalenderZonen {
            #expect(
                AllocationMonthKey.monthKey(for: kalenderDatum(identifier, 2026, 12, 31, 23, 30), calendar: kalender(identifier)) == "2026-12",
                "\(identifier)"
            )
            #expect(
                AllocationMonthKey.monthKey(for: kalenderDatum(identifier, 2027, 1, 1, 0, 30), calendar: kalender(identifier)) == "2027-01",
                "\(identifier)"
            )
        }
    }

    @Test func storedMonthStartIsTheSameInEveryZone() throws {
        let expected = try #require(AllocationMonthKey.canonicalMonthStart(for: "2026-12"))
        for identifier in Self.kalenderZonen {
            let calendar = kalender(identifier)
            for date in [
                kalenderDatum(identifier, 2026, 12, 1, 0, 30),
                kalenderDatum(identifier, 2026, 12, 15, 12),
                kalenderDatum(identifier, 2026, 12, 31, 23, 30)
            ] {
                #expect(
                    SwiftDataBudgetGroupRepository.storedMonthStart(for: date, calendar: calendar) == expected,
                    "\(identifier)"
                )
            }
        }
    }

    @Test func storedValueReadsAsTheSameMonthAfterAZoneChange() throws {
        for key in ["2026-01", "2026-03", "2026-10", "2026-12"] {
            let stored = try #require(AllocationMonthKey.canonicalMonthStart(for: key))
            #expect(AllocationMonthKey.storedMonthKey(for: stored) == key)
            for identifier in Self.kalenderZonen {
                let calendar = kalender(identifier)
                #expect(AllocationMonthKey.monthKey(for: stored, calendar: calendar) == key, "\(key) \(identifier)")
                #expect(
                    SyncFormat.monthStart(stored, calendar: calendar) == .string(key + "-01"),
                    "\(key) \(identifier)"
                )
            }
        }
    }

    @Test func midnightValuesOfOlderVersionsAreCanonicalisedInEveryZone() throws {
        let expected = try #require(AllocationMonthKey.canonicalMonthStart(for: "2026-12"))
        for identifier in Self.kalenderZonen {
            let midnight = kalenderDatum(identifier, 2026, 12, 1)
            #expect(AllocationMonthKey.storedMonthKey(for: midnight) == "2026-12", "\(identifier)")
            #expect(AllocationMonthKey.canonicalMonthStart(forStored: midnight) == expected, "\(identifier)")
        }
    }

    @Test func daylightSavingChangeDoesNotMoveTheMonthValue() throws {
        // Berlin switches on 2026-03-29 and 2026-10-25.
        let berlin = kalender("Europe/Berlin")
        for (key, day) in [("2026-03", 29), ("2026-10", 25)] {
            let month = Int(key.suffix(2))!
            let stored = SwiftDataBudgetGroupRepository.storedMonthStart(
                for: kalenderDatum("Europe/Berlin", 2026, month, day, 12), calendar: berlin
            )
            #expect(stored == AllocationMonthKey.canonicalMonthStart(for: key))
        }
    }

    @Test func allocationIDIsTheSameOnEveryDevice() throws {
        let household = UUID()
        let stored = try #require(AllocationMonthKey.canonicalMonthStart(for: "2026-12"))
        let ids = Set(Self.kalenderZonen.map {
            SyncMapping.allocationID(household: household, month: stored, calendar: kalender($0))
        })
        #expect(ids.count == 1)
    }

    @Test func calendarDayKeepsItsDateInEveryZone() {
        // A day written in one zone reads back as the same day in that zone.
        for identifier in Self.kalenderZonen {
            let calendar = kalender(identifier)
            let date = kalenderDatum(identifier, 2026, 12, 31, 23, 30)
            #expect(SyncFormat.day(date, calendar: calendar) == .string("2026-12-31"), "\(identifier)")
            let back = SyncFormat.date(fromDay: "2026-12-31", calendar: calendar)
            #expect(back == kalenderDatum(identifier, 2026, 12, 31), "\(identifier)")
        }
    }

    // MARK: - Default calendar paths (no calendar passed)

    @Test func defaultPathsAgreeWithTheDeviceCalendar() throws {
        // Without an argument every function reads the calendar of the device.
        // In-process the zone cannot be switched safely (tests run in parallel
        // and `Calendar.current` follows the same default zone), so this pins
        // the wiring of the defaults, not a live zone change.
        let device = Calendar.autoupdatingCurrent
        let household = UUID()
        let date = kalenderDatum(device.timeZone.identifier, 2026, 12, 31, 23, 30)
        let key = AllocationMonthKey.monthKey(for: date, calendar: device)
        #expect(AllocationMonthKey.monthKey(for: date) == key)
        #expect(SwiftDataBudgetGroupRepository.storedMonthStart(for: date) == AllocationMonthKey.canonicalMonthStart(for: key))
        #expect(
            SyncMapping.allocationID(household: household, month: date)
                == SyncMapping.allocationID(household: household, month: date, calendar: device)
        )
        #expect(SyncFormat.day(date) == SyncFormat.day(date, calendar: device))
        #expect(SyncFormat.monthStart(date) == SyncFormat.monthStart(date, calendar: device))
        #expect(SyncFormat.date(fromDay: "2026-12-31") == SyncFormat.date(fromDay: "2026-12-31", calendar: device))
    }

    @Test func newAllocationAndLookupShareTheDeviceCalendar() throws {
        // Stored with the default calendar, found with the default calendar,
        // also for a midnight value that an older version wrote in a far zone.
        let device = Calendar.autoupdatingCurrent
        let group = BudgetGroup(name: "Haushalt")
        let inDecember = kalenderDatum(device.timeZone.identifier, 2026, 12, 31, 23, 30)
        let allocation = BudgetGroupMonthlyAllocation(monthStart: inDecember, amount: 1_400, group: group)
        #expect(allocation.monthStart == AllocationMonthKey.canonicalMonthStart(for: "2026-12"))
        group.monthlyAllocations = [allocation]
        #expect(group.monthlyAllocation(for: inDecember)?.amount == 1_400)
        #expect(group.monthlyBudget(for: inDecember) == 1_400)
        #expect(group.monthlyAllocation(for: kalenderDatum(device.timeZone.identifier, 2027, 1, 1, 0, 30)) == nil)
        #expect(MonthStripWindow.start(of: inDecember) == MonthStripWindow.start(of: inDecember, calendar: device))
        #expect(
            BudgetPauses.monthNumber(of: inDecember) == BudgetPauses.monthNumber(of: inDecember, calendar: device)
        )
    }
}
