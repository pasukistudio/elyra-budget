import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Saving a fixed cost or savings plan after a trip must change nothing when
/// the person changed nothing: the anchor keeps its day, the markers stay.
@MainActor
extension ElyraBudgetTests {
    private func zoneCalendar(_ id: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: id)!
        return calendar
    }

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

    @Test func savingAFixedCostInAnotherZoneChangesNothing() throws {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let container = try zoneContainer()
        let anchor = berlin.date(from: DateComponents(year: 2026, month: 9, day: 15))!
        let effective = berlin.date(from: DateComponents(year: 2026, month: 9, day: 15))!
        let cost = FixedCost(
            title: "Miete", amount: 800, frequency: .monthly, schedule: .fixedDay,
            anchorDate: anchor, dayOfMonth: 15, automaticBooking: false
        )
        cost.configurationEffectiveDate = effective
        container.mainContext.insert(cost)
        let repository = SwiftDataFixedCostRepository(modelContext: container.mainContext, calendar: newYork)
        // What the editor shows in New York: the same day, as midnight there.
        let draft = FixedCostDraft(
            title: "Miete", amount: 800, frequency: .monthly, schedule: .fixedDay,
            anchorDate: OccurrenceDay.start(of: anchor, calendar: newYork),
            automaticBooking: false, reminderEnabled: cost.reminderEnabled,
            isPaused: false, pauseUntil: anchor, note: cost.note, budget: nil, group: nil
        )

        try repository.save(draft, to: cost)

        #expect(cost.anchorDate == anchor)
        #expect(cost.dayOfMonth == 15)
        #expect(cost.configurationEffectiveDate == effective)
        // Open occurrences from before today stay open.
        let before = cost.occurrenceDates(through: berlin.date(from: DateComponents(year: 2026, month: 12, day: 1))!, calendar: berlin)
        #expect(before.count == 3)
    }

    @Test func aRawEveningAnchorKeepsItsDayWhenSavedInAnotherZone() throws {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let container = try zoneContainer()
        let anchor = berlin.date(from: DateComponents(year: 2026, month: 9, day: 15))!
        let cost = FixedCost(
            title: "Miete", amount: 800, frequency: .monthly, schedule: .fixedDay,
            anchorDate: anchor, dayOfMonth: 15, automaticBooking: false
        )
        container.mainContext.insert(cost)
        let repository = SwiftDataFixedCostRepository(modelContext: container.mainContext, calendar: newYork)
        // The raw stored instant, which is the evening of the 14th in New York.
        let draft = FixedCostDraft(
            title: "Miete", amount: 900, frequency: .monthly, schedule: .fixedDay,
            anchorDate: anchor, automaticBooking: false, reminderEnabled: cost.reminderEnabled,
            isPaused: false, pauseUntil: anchor, note: cost.note, budget: nil, group: nil
        )

        try repository.save(draft, to: cost)

        #expect(cost.dayOfMonth == 15)
        #expect(cost.anchorDate == anchor)
        #expect(cost.amount == 900)
    }

    @Test func savingASavingsPlanInAnotherZoneChangesNothing() throws {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let container = try zoneContainer()
        let anchor = berlin.date(from: DateComponents(year: 2026, month: 9, day: 15))!
        let goal = SavingsGoal(
            name: "Urlaub", targetAmount: 1000, targetDate: nil,
            contributionAmount: 50, anchorDate: anchor, automaticBooking: false
        )
        goal.dayOfMonth = 15
        container.mainContext.insert(goal)
        let repository = SwiftDataSavingsRepository(modelContext: container.mainContext, calendar: newYork)
        let draft = SavingsGoalDraft(
            name: "Urlaub", type: .goal, iconName: goal.iconName, iconColorHex: goal.iconColorHex,
            targetAmount: 1000, targetDate: nil, contributionAmount: 50,
            frequency: goal.frequency, schedule: goal.schedule,
            anchorDate: OccurrenceDay.start(of: anchor, calendar: newYork),
            automaticBooking: false, note: goal.note, budget: nil, fixedCost: nil, group: nil
        )

        try repository.save(draft, to: goal)

        #expect(goal.anchorDate == anchor)
        #expect(goal.dayOfMonth == 15)
    }

    @Test func syncDayKeepsTheDayAcrossZones() {
        let berlin = zoneCalendar("Europe/Berlin")
        let newYork = zoneCalendar("America/New_York")
        let midnight = berlin.date(from: DateComponents(year: 2026, month: 12, day: 1))!

        #expect(SyncFormat.day(midnight, calendar: berlin) == .string("2026-12-01"))
        #expect(SyncFormat.day(midnight, calendar: newYork) == .string("2026-12-01"))
    }
}
