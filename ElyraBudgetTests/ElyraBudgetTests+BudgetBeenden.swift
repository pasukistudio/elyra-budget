import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Ending a budget must not change earlier months (#424). The scenarios go
/// through the repository, as the dialogs do.
@MainActor
struct BudgetBeendenTests {
    private let calendar = Calendar.current

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func month(_ offset: Int, day: Int = 1) -> Date {
        let start = calendar.dateInterval(of: .month, for: .now)!.start
        let monthStart = calendar.date(byAdding: .month, value: offset, to: start)!
        return calendar.date(byAdding: .day, value: day - 1, to: monthStart)!.addingTimeInterval(12 * 3600)
    }

    private struct Figures: Equatable {
        var limit: [Decimal] = []
        var spent: [Decimal] = []
        var categories: [String] = []
        var freeForRemainingDays: [Decimal] = []
        var allowance: [Decimal] = []
        var openFixed: [Decimal] = []
        var reportExpenses: [Decimal] = []
    }

    /// What overview, statistics, day budget and export show for the months.
    private func figures(
        _ context: ModelContext, area: BudgetGroup, months: [Int] = [-2, -1, 0]
    ) throws -> Figures {
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>())
        let budgets = try context.fetch(FetchDescriptor<Budget>())
        let transactions = try context.fetch(FetchDescriptor<Transaction>())
        let fixedCosts = try context.fetch(FetchDescriptor<FixedCost>())
        let goals = try context.fetch(FetchDescriptor<SavingsGoal>())
        var result = Figures()
        for offset in months {
            let month = month(offset)
            let limit = BudgetPlanFigures.monthlyLimit(
                selected: area, groups: groups, budgets: budgets, currencyCode: "EUR", month: month
            )
            let inArea = transactions.filter {
                AreaScope.contains($0.effectiveGroup, selected: area, currencyCode: "EUR")
                    && $0.date.isInSameMonth(as: month)
            }
            let summary = AnalyticsSummary(transactions: inArea)
            let day = DayBudget(
                month: month, limit: limit, transactions: transactions, fixedCosts: fixedCosts,
                savingsGoals: goals,
                inArea: { AreaScope.contains($0, selected: area, currencyCode: "EUR") }
            )
            result.limit.append(limit)
            result.spent.append(summary.spent)
            result.categories.append(summary.categories.map { "\($0.name)=\($0.amount)" }.joined(separator: ","))
            result.freeForRemainingDays.append(day.freeForRemainingDays)
            result.allowance.append(day.allowance)
            result.openFixed.append(day.openFixed)
            result.reportExpenses.append(TransactionExportService.reportTotals(of: inArea).expenses)
        }
        return result
    }

    /// An area without monthly budget of its own: the limit is the sum of the
    /// budgets. Food has bookings in the two months before and, if asked, in
    /// the current one.
    private func household(
        _ context: ModelContext, bookingThisMonth: Bool, monthlyBudget: Decimal = 0
    ) -> (area: BudgetGroup, food: Budget, fun: Budget) {
        let area = BudgetGroup(name: "Haushalt", standardMonthlyBudget: monthlyBudget)
        context.insert(area)
        let food = Budget(name: "Lebensmittel", limit: 400, group: area, sortOrder: 0)
        let fun = Budget(name: "Freizeit", limit: 200, group: area, sortOrder: 1)
        context.insert(food)
        context.insert(fun)
        var offsets = [-2, -1]
        if bookingThisMonth { offsets.append(0) }
        for offset in offsets {
            context.insert(Transaction(title: "Einkauf \(offset)", amount: 100, date: month(offset, day: 2),
                                       budget: food, group: area))
        }
        context.insert(Transaction(title: "Kino", amount: 30, date: month(-1, day: 4), budget: fun, group: area))
        return (area, food, fun)
    }

    @Test func endingWithABookingThisMonthKeepsItUntilTheMonthEnds() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, _) = household(context, bookingThisMonth: true)
        try context.save()
        let before = try figures(context, area: area, months: [-2, -1, 0, 1])

        try SwiftDataBudgetRepository(modelContext: context).archive(food, remaining: [])

        let after = try figures(context, area: area, months: [-2, -1, 0, 1])
        #expect(Array(after.limit[0...2]) == Array(before.limit[0...2]))
        #expect(Array(after.spent[0...2]) == Array(before.spent[0...2]))
        #expect(Array(after.freeForRemainingDays[0...2]) == Array(before.freeForRemainingDays[0...2]))
        #expect(after.limit[3] == 200, "gone from next month on")
        #expect(after.limit[2] == 600, "still counts this month")
        #expect(try context.fetch(FetchDescriptor<Transaction>()).count == 4)
    }

    @Test func endingWithoutABookingThisMonthRemovesItAtOnce() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, _) = household(context, bookingThisMonth: false)
        try context.save()
        let before = try figures(context, area: area)

        try SwiftDataBudgetRepository(modelContext: context).archive(food, remaining: [])

        let after = try figures(context, area: area)
        #expect(Array(after.limit[0...1]) == Array(before.limit[0...1]), "earlier months unchanged")
        #expect(Array(after.spent[0...1]) == Array(before.spent[0...1]))
        #expect(Array(after.allowance[0...1]) == Array(before.allowance[0...1]))
        #expect(Array(after.reportExpenses[0...1]) == Array(before.reportExpenses[0...1]))
        #expect(after.limit[2] == 200, "gone from this month on")
        #expect(before.limit[2] == 600)
    }

    @Test func aMonthlyBudgetOfTheAreaStaysWhateverHappens() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, _) = household(context, bookingThisMonth: false, monthlyBudget: 1000)
        try context.save()
        let before = try figures(context, area: area)
        try SwiftDataBudgetRepository(modelContext: context).archive(food, remaining: [])
        #expect(try figures(context, area: area) == before)
    }

    @Test func fixedCostsStayOutOfABudgetThatDoesNotCountThem() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let area = BudgetGroup(name: "Haushalt", standardMonthlyBudget: 1000)
        context.insert(area)
        let living = Budget(name: "Wohnen", limit: 0, includesFixedCosts: false, group: area)
        context.insert(living)
        let rent = FixedCost(title: "Miete", amount: 700, anchorDate: month(-3, day: 28), dayOfMonth: 28,
                             automaticBooking: false, budget: living, group: area)
        context.insert(rent)
        for offset in [-2, -1] {
            let booking = Transaction(title: "Miete \(offset)", amount: 700, date: month(offset, day: 28),
                                      budget: living, group: area)
            booking.fixedCostID = rent.id
            booking.fixedCostOccurrenceDate = month(offset, day: 28)
            context.insert(booking)
        }
        try context.save()
        let before = try figures(context, area: area, months: [-2, -1])
        #expect(before.spent == [0, 0])

        try SwiftDataBudgetRepository(modelContext: context).archive(living, remaining: [])

        #expect(try figures(context, area: area, months: [-2, -1]) == before)
        #expect(living.includesFixedCosts == false)
        #expect(try context.fetch(FetchDescriptor<Transaction>()).allSatisfy { $0.budget === living })
    }

    @Test func aUsedBudgetCannotBeDeletedButAnUnusedOneCan() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, _) = household(context, bookingThisMonth: true)
        let unused = Budget(name: "Leer", limit: 50, group: area, sortOrder: 2)
        context.insert(unused)
        let withCost = Budget(name: "Nur Fixkosten", group: area, sortOrder: 3)
        context.insert(withCost)
        context.insert(FixedCost(title: "Abo", amount: 5, anchorDate: month(-1, day: 1), dayOfMonth: 1,
                                 automaticBooking: false, budget: withCost, group: area))
        try context.save()
        let repository = SwiftDataBudgetRepository(modelContext: context)

        #expect(throws: BudgetError.self) { try repository.delete(food, remaining: []) }
        #expect(throws: BudgetError.self) { try repository.delete(withCost, remaining: []) }
        try repository.delete(unused, remaining: [])

        let names = try context.fetch(FetchDescriptor<Budget>()).map(\.name).sorted()
        #expect(names == ["Freizeit", "Lebensmittel", "Nur Fixkosten"])
        #expect(try context.fetch(FetchDescriptor<Transaction>()).count == 4)
    }

    @Test func restoringLeavesTheMonthsInBetweenAsTheyWere() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, _) = household(context, bookingThisMonth: false)
        try context.save()
        let repository = SwiftDataBudgetRepository(modelContext: context)
        // Ended three months ago (no booking that month), back this month.
        let endedAt = month(-4)
        try repository.archive(food, remaining: [], now: endedAt, calendar: calendar)
        try context.save()
        // Months -3, -2 and -1 have bookings only for -2 and -1 (see household).
        let during = try figures(context, area: area, months: [-3, -2, -1])

        try repository.restore(food, sortOrder: 0, now: month(0, day: 5), calendar: calendar)

        #expect(!food.isArchived)
        #expect(try figures(context, area: area, months: [-3, -2, -1]) == during)
        #expect(during.limit[0] == 200, "no booking, not counted in the gap")
        #expect(during.limit[1] == 600, "a month with bookings keeps counting")
        let now = try figures(context, area: area, months: [0, 1])
        #expect(now.limit == [600, 600], "counts again from the restart month on")
    }

    @Test func aBudgetCanBeEndedAndRestoredSeveralTimes() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let area = BudgetGroup(name: "Haushalt")
        context.insert(area)
        let food = Budget(name: "Lebensmittel", limit: 400, group: area)
        context.insert(food)
        try context.save()
        let repository = SwiftDataBudgetRepository(modelContext: context)

        try repository.archive(food, remaining: [], now: month(-8), calendar: calendar)
        try repository.restore(food, sortOrder: 0, now: month(-6), calendar: calendar)
        try repository.archive(food, remaining: [], now: month(-3), calendar: calendar)
        try repository.restore(food, sortOrder: 0, now: month(-1), calendar: calendar)

        let counts = [-9, -8, -7, -6, -5, -4, -3, -2, -1, 0].map { food.countsTowardsLimit(in: month($0)) }
        #expect(counts == [true, false, false, true, true, true, false, false, true, true])
    }

    @Test func restoringInTheSameMonthChangesNothing() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, _) = household(context, bookingThisMonth: true)
        try context.save()
        let before = try figures(context, area: area, months: [-2, -1, 0, 1])
        let repository = SwiftDataBudgetRepository(modelContext: context)

        try repository.archive(food, remaining: [])
        try repository.restore(food, sortOrder: 0)

        #expect(try figures(context, area: area, months: [-2, -1, 0, 1]) == before)
        #expect(food.pausedPeriods.isEmpty)
    }

    @Test func aBudgetWithTheSameNameIsFoundInItsAreaOnly() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, _) = household(context, bookingThisMonth: false)
        let other = BudgetGroup(name: "Reisen")
        context.insert(other)
        try context.save()
        let repository = SwiftDataBudgetRepository(modelContext: context)

        #expect(try repository.archivedBudget(named: "lebensmittel", in: area) == nil, "active ones are not offered")
        try repository.archive(food, remaining: [])
        #expect(try repository.archivedBudget(named: "  LEBENSMITTEL ", in: area) === food)
        #expect(try repository.archivedBudget(named: "Lebensmittel", in: other) == nil)
        #expect(try repository.archivedBudget(named: "Essen", in: area) == nil)
        #expect(try repository.archivedBudget(named: "   ", in: area) == nil)
    }

    @Test func theGapReachesOtherDevicesAndTheBackup() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        try first.fill()
        let budget = try #require(first.all(Budget.self).first)
        let id = budget.id
        let repository = SwiftDataBudgetRepository(modelContext: first.context)
        try repository.archive(budget, remaining: [], now: month(-4), calendar: calendar)
        try repository.restore(budget, sortOrder: 0, now: month(0, day: 3), calendar: calendar)
        let gap = budget.pausedPeriods
        #expect(!gap.isEmpty)
        try await first.sync()

        let second = try FakeDevice(server: server)
        try await second.sync()
        let copy = try #require(second.all(Budget.self).first { $0.id == id })
        #expect(copy.pausedPeriods == gap)
        #expect(!copy.isArchived)
        #expect(copy.countsTowardsLimit(in: month(-2)) == budget.countsTowardsLimit(in: month(-2)))

        let uploads = server.uploads
        try await second.sync()
        #expect(server.uploads == uploads, "nothing goes back and forth")

        let data = try ElyraBudgetBackupService.exportData(from: first.context)
        let third = try FakeDevice(server: FakeSyncServer())
        try ElyraBudgetBackupService.importData(data, into: third.context)
        #expect(try third.all(Budget.self).first { $0.id == id }?.pausedPeriods == gap)
    }

    @Test func anEndedBudgetIsNotUsedByAutomaticBookings() {
        let budget = Budget(name: "Wohnen")
        #expect(budget.ifActive === budget)
        budget.isArchived = true
        #expect(budget.ifActive == nil)
    }

    @Test func gapsAreStoredAsMonthNumbersAndSurviveGarbage() {
        let stored = BudgetPauses.adding(from: 24_300, until: 24_303, to: "")
        #expect(stored == "24300:24303")
        #expect(BudgetPauses.adding(from: 5, until: 5, to: stored) == stored)
        #expect(BudgetPauses.periods(in: "x;1:2;3").count == 1)
    }

    /// Acceptance: a deleted budget stays in the months where it was used.
    @Test func aDeletedBudgetStaysVisibleAndUnchangedInEarlierMonths() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, fun) = household(context, bookingThisMonth: false)
        try context.save()
        let before = try figures(context, area: area, months: [-2, -1])
        let repository = SwiftDataBudgetRepository(modelContext: context)

        try repository.remove(food, remaining: [fun])

        #expect(try figures(context, area: area, months: [-2, -1]) == before)
        #expect(food.isHidden && food.isArchived)
        #expect(food.transactions?.count == 2, "its bookings keep it")
        #expect(food.countsTowardsLimit(in: month(-2)) && food.countsTowardsLimit(in: month(-1)))
        #expect(!food.countsTowardsLimit(in: month(0)) && !food.countsTowardsLimit(in: month(1)))
        #expect(food.name == "Lebensmittel" && food.limit == 400)
        #expect(try repository.archivedBudget(named: "Lebensmittel", in: area) == nil, "no restore offer")
        // The bookings still show the name in the export.
        let csv = TransactionExportService.csv(
            transactions: try context.fetch(FetchDescriptor<Transaction>()),
            calendar: calendar, currencyCode: "EUR", dialect: .german
        )
        #expect(csv.contains("Lebensmittel"))
        // Nothing left that points to it: it can go for good.
        try context.fetch(FetchDescriptor<Transaction>()).filter { $0.budget === food }.forEach(context.delete)
        try context.save()
        try repository.purgeHidden()
        #expect(try context.fetch(FetchDescriptor<Budget>()).map(\.name) == ["Freizeit"])
    }

    @Test func deletingWithABookingThisMonthKeepsItUntilTheMonthEnds() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, _) = household(context, bookingThisMonth: true)
        try context.save()
        let before = try figures(context, area: area, months: [-2, -1, 0])

        try SwiftDataBudgetRepository(modelContext: context).remove(food)

        #expect(try figures(context, area: area, months: [-2, -1, 0]) == before)
        #expect(food.countsTowardsLimit(in: month(0)))
        #expect(!food.countsTowardsLimit(in: month(1)))
    }

    @Test func deletingAnUnusedBudgetRemovesItForGood() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, _, _) = household(context, bookingThisMonth: false)
        let empty = Budget(name: "Leer", group: area)
        context.insert(empty)
        try context.save()
        try SwiftDataBudgetRepository(modelContext: context).remove(empty)
        #expect(try context.fetch(FetchDescriptor<Budget>()).map(\.name).sorted() == ["Freizeit", "Lebensmittel"])
    }

    @Test func theHiddenFlagReachesOtherDevices() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        try first.fill()
        let budget = try #require(first.all(Budget.self).first)
        let id = budget.id
        try SwiftDataBudgetRepository(modelContext: first.context).remove(budget)
        #expect(budget.isHidden)
        try await first.sync()
        let second = try FakeDevice(server: server)
        try await second.sync()
        let copy = try #require(second.all(Budget.self).first { $0.id == id })
        #expect(copy.isHidden && copy.isArchived)
    }

    /// A budget ended before the end date was recorded must not come back
    /// when it is deleted or edited later.
    @Test func deletingOrEditingAnOldEndedBudgetKeepsItsEnd() throws {
        let keepAlive = try container()
        let context = keepAlive.mainContext
        defer { withExtendedLifetime(keepAlive) {} }
        let (area, food, _) = household(context, bookingThisMonth: false)
        food.isArchived = true
        food.archivedAt = nil
        food.updatedAt = month(-1, day: 10)
        try context.save()
        let repository = SwiftDataBudgetRepository(modelContext: context)

        try repository.save(BudgetDraft(name: "Essen", iconName: food.iconName, iconColorHex: food.iconColorHex,
                                        limit: 400, includesFixedCosts: true, group: area), to: food)
        try repository.remove(food)

        #expect(food.countsTowardsLimit(in: month(-1)))
        #expect(!food.countsTowardsLimit(in: month(0)), "does not come back")
        try repository.remove(food)
        #expect(!food.countsTowardsLimit(in: month(0)))
    }
}
