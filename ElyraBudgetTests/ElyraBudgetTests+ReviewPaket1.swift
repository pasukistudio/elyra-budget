import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func paketContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private var paketCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func paketDate(_ y: Int, _ m: Int, _ d: Int) -> Date {
        paketCalendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    @Test func schedulersDoNotBookIntoAnEndedBudget() throws {
        let keepAlive = try paketContainer()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let area = BudgetGroup(name: "Haushalt")
        let budget = Budget(name: "Wohnen", limit: 900, group: area)
        context.insert(area)
        context.insert(budget)
        let rent = FixedCost(amount: 700, anchorDate: paketDate(2026, 12, 1), dayOfMonth: 1)
        rent.title = "Miete"
        rent.automaticBooking = true
        rent.budget = budget
        rent.group = area
        rent.configurationEffectiveDate = paketDate(2026, 12, 1)
        context.insert(rent)
        let goal = SavingsGoal(
            name: "Urlaub", contributionAmount: 50,
            anchorDate: paketDate(2026, 12, 1), automaticBooking: true
        )
        goal.budget = budget
        goal.group = area
        context.insert(goal)
        budget.isArchived = true
        budget.archivedAt = paketDate(2026, 11, 15)
        try context.save()

        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [rent], savingsGoals: [goal], transactions: [],
            modelContext: context, through: paketDate(2026, 12, 2), calendar: paketCalendar
        )
        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal], transactions: [],
            modelContext: context, through: paketDate(2026, 12, 2), calendar: paketCalendar
        )

        let booked = try context.fetch(FetchDescriptor<Transaction>())
        #expect(booked.count >= 2)
        let titles: Set<String> = Set(booked.map(\.title))
        #expect(titles == ["Miete", "Urlaub"])
        #expect(booked.allSatisfy { $0.budget == nil && $0.group === area })
        #expect(!budget.countsTowardsLimit(in: paketDate(2026, 12, 2), calendar: paketCalendar))
    }

    @Test func watchDoesNotOfferEndedBudgetsAndSumsStayTheSame() throws {
        let context = ModelContext(try paketContainer())
        let area = BudgetGroup(name: "Privat")
        let food = Budget(name: "Essen", limit: 300, group: area)
        let fun = Budget(name: "Freizeit", limit: 100, group: area)
        context.insert(area)
        context.insert(food)
        context.insert(fun)
        let cinema = Transaction(amount: 26, date: paketDate(2026, 12, 3), budget: fun)
        context.insert(cinema)
        func snapshot() -> WatchSnapshot {
            WatchSnapshotBuilder.build(
                area: area, areas: [area], budgets: [food, fun], transactions: [cinema],
                hasPro: true, currencyCode: "EUR", month: paketDate(2026, 12, 10),
                now: paketDate(2026, 12, 10), calendar: paketCalendar
            )
        }
        let before = snapshot()

        fun.isArchived = true
        fun.archivedAt = paketDate(2026, 12, 10)
        let after = snapshot()

        #expect(after.limit == before.limit)
        #expect(after.spent == before.spent)
        #expect(after.remaining == before.remaining)
        #expect(after.budgets.count == 2)
        #expect(after.bookableBudgets.map(\.name) == ["Essen"])
        let decoded = try JSONDecoder().decode(
            WatchSnapshot.BudgetLine.self,
            from: try JSONEncoder().encode(after.budgets.first { $0.name == "Freizeit" })
        )
        #expect(decoded.isEnded == true)
    }

    @Test func watchExpenseForAnEndedBudgetIsBookedWithoutBudget() throws {
        let context = ModelContext(try paketContainer())
        let area = BudgetGroup(name: "Privat")
        let fun = Budget(name: "Freizeit", limit: 100, group: area)
        context.insert(area)
        context.insert(fun)
        fun.isArchived = true
        try context.save()

        let request = WatchExpenseRequest(amount: 9, budgetID: fun.id, areaID: area.id)
        let outcome = WatchExpenseIntake.book(request, in: context).outcome

        let booked = try context.fetch(FetchDescriptor<Transaction>())
        #expect(outcome == .booked)
        #expect(booked.first?.budget == nil)
        #expect(booked.first?.group === area)
        #expect(booked.first?.title == "Freizeit")
    }

    @Test func watchAreasFollowTheOrderOfTheApp() throws {
        let context = ModelContext(try paketContainer())
        let older = BudgetGroup(name: "Alt")
        older.createdAt = paketDate(2026, 1, 1)
        older.sortOrder = 1
        let newer = BudgetGroup(name: "Neu")
        newer.createdAt = paketDate(2026, 6, 1)
        newer.sortOrder = 0
        context.insert(older)
        context.insert(newer)
        try context.save()

        let snapshot = try WatchSyncService.makeSnapshot(
            context: context, hasPro: true, persistedAreaID: "",
            now: paketDate(2026, 12, 10), calendar: paketCalendar
        )

        #expect(snapshot.areas.map(\.name) == ["Neu", "Alt"])
        #expect(snapshot.areaName == "Neu")
    }

    @Test func managingBudgetsShowsOnlyTheChosenAreaAndKeepsTheOthersOrder() throws {
        let context = ModelContext(try paketContainer())
        let home = BudgetGroup(name: "Privat")
        let trip = BudgetGroup(name: "USA")
        let a = Budget(name: "A", group: home, sortOrder: 0)
        let b = Budget(name: "B", group: home, sortOrder: 1)
        let foreign = Budget(name: "C", group: trip, sortOrder: 5)
        [home, trip].forEach(context.insert)
        [a, b, foreign].forEach(context.insert)

        let shown = Budget.inArea(home, of: [a, b, foreign])
        #expect(shown.map(\.name) == ["A", "B"])
        try SwiftDataBudgetRepository(modelContext: context).reorder(shown.reversed())

        let orders: [Int] = [a.sortOrder, b.sortOrder, foreign.sortOrder]
        let expected: [Int] = [1, 0, 5]
        #expect(orders == expected)
    }

    @Test func aTypedNameSurvivesAChangedProfile() {
        var draft = NameDraft()
        draft.load("Alt")
        draft.text = "Neu "
        draft.load("Alt")
        #expect(draft.text == "Neu ")
        #expect(draft.commit() == "Neu")
        #expect(draft.commit() == nil)
        draft.load("Vom Abgleich")
        #expect(draft.text == "Vom Abgleich")
    }

    @Test func newBookingFromAnotherMonthIsDatedInThatMonth() {
        let now = paketDate(2026, 12, 17)
        func day(_ month: Date) -> Int {
            let date = DayBudget.bookingDate(inMonth: month, now: now, calendar: paketCalendar)
            let parts = paketCalendar.dateComponents([.month, .day], from: date)
            return (parts.month ?? 0) * 100 + (parts.day ?? 0)
        }
        #expect(day(paketDate(2026, 12, 1)) == 1217)
        #expect(day(paketDate(2026, 11, 1)) == 1130)
        #expect(day(paketDate(2027, 1, 1)) == 101)
    }

    @Test func editingASavingsGoalKeepsItsArea() {
        let home = BudgetGroup(name: "Privat")
        let trip = BudgetGroup(name: "USA")
        let goal = SavingsGoal(name: "Urlaub", group: trip)

        #expect(SavingsGoalEditorView(goal: goal, budgets: [], group: home).group === trip)
        #expect(SavingsGoalEditorView(goal: nil, budgets: [], group: home).group === home)
    }
}
