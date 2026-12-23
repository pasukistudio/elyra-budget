import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func zoneContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func zoneCalendar(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    private func zoneDate(_ calendar: Calendar, _ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    // MARK: Fixkosten

    @Test func automaticFixedCostBookingsAreNotRepeatedAfterATimeZoneChange() throws {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let container = try zoneContainer()
        let context = container.mainContext
        let cost = FixedCost(
            title: "Miete", amount: 800, frequency: .monthly, schedule: .firstDayOfMonth,
            anchorDate: zoneDate(berlin, 2026, 10, 1), dayOfMonth: 1, automaticBooking: true
        )
        context.insert(cost)
        let today = zoneDate(berlin, 2026, 12, 5)

        func run(_ calendar: Calendar) throws -> Int {
            let existing = try context.fetch(FetchDescriptor<Transaction>())
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: [cost], savingsGoals: [], transactions: existing,
                modelContext: context, through: today, calendar: calendar
            )
            return try context.fetch(FetchDescriptor<Transaction>()).count
        }

        let inBerlin = try run(berlin)
        #expect(inBerlin == 3)
        #expect(try run(newYork) == inBerlin)
        #expect(try run(berlin) == inBerlin)
        #expect(try run(newYork) == inBerlin)
    }

    @Test func bookingsMadeInNewYorkAreNotRepeatedInBerlin() throws {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let container = try zoneContainer()
        let context = container.mainContext
        let cost = FixedCost(
            title: "Abo", amount: 10, frequency: .monthly, schedule: .firstDayOfMonth,
            anchorDate: zoneDate(newYork, 2026, 10, 1), dayOfMonth: 1, automaticBooking: true
        )
        context.insert(cost)
        let today = zoneDate(newYork, 2026, 12, 5)

        func run(_ calendar: Calendar) throws -> Int {
            let existing = try context.fetch(FetchDescriptor<Transaction>())
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: [cost], savingsGoals: [], transactions: existing,
                modelContext: context, through: today, calendar: calendar
            )
            return try context.fetch(FetchDescriptor<Transaction>()).count
        }

        let inNewYork = try run(newYork)
        #expect(inNewYork == 3)
        #expect(try run(berlin) == inNewYork)
    }

    @Test func manualFixedCostStaysBookedAfterATimeZoneChange() throws {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let cost = FixedCost(
            title: "Versicherung", amount: 50, frequency: .monthly, schedule: .firstDayOfMonth,
            anchorDate: zoneDate(berlin, 2026, 11, 1), dayOfMonth: 1, automaticBooking: false
        )
        let booking = Transaction(
            title: "Versicherung", amount: 50, date: zoneDate(berlin, 2026, 12, 1), type: .expense
        )
        booking.fixedCostID = cost.id
        booking.fixedCostOccurrenceDate = zoneDate(berlin, 2026, 12, 1)
        let today = zoneDate(berlin, 2026, 12, 5)

        let inBerlin = FixedCostScheduler.pendingManualBookings(
            fixedCosts: [cost], transactions: [booking], through: today, calendar: berlin
        ).map(\.dueDate)
        let inNewYork = FixedCostScheduler.pendingManualBookings(
            fixedCosts: [cost], transactions: [booking], through: today, calendar: newYork
        ).map(\.dueDate)

        #expect(inBerlin.count == 1) // only November is still open
        #expect(inNewYork.count == 1)
    }

    // MARK: Sparen

    @Test func automaticSavingsBookingsAreNotRepeatedAfterATimeZoneChange() throws {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let container = try zoneContainer()
        let context = container.mainContext
        let goal = SavingsGoal(
            name: "Urlaub", type: .reserve, contributionAmount: 25, frequency: .monthly,
            schedule: .firstDayOfMonth, anchorDate: zoneDate(berlin, 2026, 10, 1),
            automaticBooking: true
        )
        context.insert(goal)
        let today = zoneDate(berlin, 2026, 12, 5)

        func run(_ calendar: Calendar) throws -> Int {
            let existing = try context.fetch(FetchDescriptor<Transaction>())
            try SavingsGoalScheduler.processAutomaticBookings(
                goals: [goal], transactions: existing, modelContext: context,
                through: today, calendar: calendar
            )
            return try context.fetch(FetchDescriptor<Transaction>()).count
        }

        let inBerlin = try run(berlin)
        #expect(inBerlin == 3)
        #expect(try run(newYork) == inBerlin)
        #expect(try run(berlin) == inBerlin)
    }

    // MARK: Bestehende Kennungen bleiben gleich

    @Test func markersAndIDsStayTheSameWithoutATimeZoneChange() throws {
        let id = UUID()
        for identifier in ["Europe/Berlin", "America/New_York", "Asia/Tokyo", "UTC"] {
            let calendar = zoneCalendar(identifier)
            let date = zoneDate(calendar, 2026, 12, 1)
            #expect(FixedCostScheduler.marker(for: id, date: date, calendar: calendar) == "\(id.uuidString)-2026-12-1")
            #expect(SavingsGoalScheduler.marker(for: id, date: date, calendar: calendar) == "\(id.uuidString)-2026-12-1")
        }

        // The ID of a booking is derived from the marker at creation, in the
        // zone it was created in. It must not depend on later zone changes.
        let newYork = zoneCalendar("America/New_York")
        let container = try zoneContainer()
        let context = container.mainContext
        let cost = FixedCost(
            title: "Miete", amount: 800, frequency: .monthly, schedule: .firstDayOfMonth,
            anchorDate: zoneDate(newYork, 2026, 12, 1), dayOfMonth: 1, automaticBooking: true
        )
        context.insert(cost)
        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [cost], savingsGoals: [], transactions: [], modelContext: context,
            through: zoneDate(newYork, 2026, 12, 5), calendar: newYork
        )
        let booking = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(booking.id == DeterministicID.uuid(for: "fixedcost-booking|\(cost.id.uuidString)-2026-12-1"))
    }

    @Test func timesOfDayInTheSameZoneKeepTheirDay() {
        let id = UUID()
        let calendar = zoneCalendar("Europe/Berlin")
        // A booking date edited to an arbitrary time keeps its calendar day.
        for (hour, minute) in [(0, 0), (0, 30), (9, 0), (9, 30), (12, 0), (14, 45), (23, 59)] {
            let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: hour, minute: minute))!
            #expect(FixedCostScheduler.marker(for: id, date: date, calendar: calendar) == "\(id.uuidString)-2026-12-1")
        }
    }

    // MARK: Tägliche und wöchentliche Pläne

    @Test func weeklyFixedCostKeepsItsWeekdayAfterATimeZoneChange() throws {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let cost = FixedCost(
            title: "Wochenmarkt", amount: 20, frequency: .weekly,
            anchorDate: zoneDate(berlin, 2026, 12, 1), automaticBooking: true
        )
        let today = zoneDate(berlin, 2026, 12, 20)

        let inBerlin = cost.occurrenceDates(through: today, calendar: berlin)
        let inNewYork = cost.occurrenceDates(through: zoneDate(newYork, 2026, 12, 20), calendar: newYork)

        #expect(inBerlin.map { berlin.component(.day, from: $0) } == [1, 8, 15])
        #expect(inNewYork.map { newYork.component(.day, from: $0) } == [1, 8, 15])
    }

    @Test func weeklyAndDailyBookingsAreNotRepeatedAfterATimeZoneChange() throws {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let container = try zoneContainer()
        let context = container.mainContext
        let weekly = FixedCost(
            title: "Wöchentlich", amount: 20, frequency: .weekly,
            anchorDate: zoneDate(berlin, 2026, 12, 1), automaticBooking: true
        )
        let daily = FixedCost(
            title: "Täglich", amount: 1, frequency: .daily,
            anchorDate: zoneDate(berlin, 2026, 12, 1), automaticBooking: true
        )
        let goal = SavingsGoal(
            name: "Woche", type: .reserve, contributionAmount: 5, frequency: .weekly,
            anchorDate: zoneDate(berlin, 2026, 12, 1), automaticBooking: true
        )
        context.insert(weekly)
        context.insert(daily)
        context.insert(goal)
        let today = zoneDate(berlin, 2026, 12, 20)

        func run(_ calendar: Calendar) throws -> Int {
            let existing = try context.fetch(FetchDescriptor<Transaction>())
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: [weekly, daily], savingsGoals: [], transactions: existing,
                modelContext: context, through: today, calendar: calendar
            )
            let afterCosts = try context.fetch(FetchDescriptor<Transaction>())
            try SavingsGoalScheduler.processAutomaticBookings(
                goals: [goal], transactions: afterCosts, modelContext: context,
                through: today, calendar: calendar
            )
            return try context.fetch(FetchDescriptor<Transaction>()).count
        }

        let inBerlin = try run(berlin)
        #expect(inBerlin == 3 + 20 + 3)
        #expect(try run(newYork) == inBerlin)
        #expect(try run(berlin) == inBerlin)
    }
}

/// A long way east: the midnight a booking was made with is an evening there,
/// but no zone exists in which it was the next midnight.
@MainActor
struct WeitNachOstenTests {
    private func calendar(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    @Test(arguments: [
        ("America/New_York", "Asia/Tokyo"), ("America/Los_Angeles", "Asia/Tokyo"),
        ("America/Los_Angeles", "Australia/Sydney"), ("America/New_York", "Pacific/Auckland"),
        ("Europe/London", "Pacific/Auckland"), ("Pacific/Honolulu", "Asia/Tokyo"),
        // To the west as before.
        ("Europe/Berlin", "America/New_York"), ("Pacific/Auckland", "Asia/Tokyo"),
        ("Asia/Tokyo", "Europe/London")
    ])
    func aBookingKeepsItsDay(made: String, seen: String) throws {
        let home = calendar(made)
        let away = calendar(seen)
        let midnight = try #require(home.date(from: DateComponents(year: 2026, month: 11, day: 30)))

        #expect(OccurrenceDay.dayKey(for: midnight, calendar: away) == "2026-11-30")
        let shown = OccurrenceDay.bookingDate(midnight, occurrence: midnight, calendar: away)
        #expect(away.component(.month, from: shown) == 11)
        #expect(away.component(.day, from: shown) == 30)
    }
}
