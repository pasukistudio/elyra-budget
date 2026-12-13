import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
struct BuchungRueckgaengigTests {
    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.autoupdatingCurrent.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func manualCost(_ title: String, amount: Decimal, in context: ModelContext) throws -> FixedCost {
        let cost = FixedCost(
            title: title, amount: amount, anchorDate: day(2026, 1, 1), dayOfMonth: 1,
            automaticBooking: false
        )
        context.insert(cost)
        try context.save()
        return cost
    }

    private func due(_ cost: FixedCost, _ context: ModelContext, through date: Date) throws -> [FixedCostDueItem] {
        FixedCostScheduler.pendingManualBookings(
            fixedCosts: [cost],
            transactions: try context.fetch(FetchDescriptor<Transaction>()),
            through: date
        )
    }

    private func transactions(_ context: ModelContext) throws -> [Transaction] {
        try context.fetch(FetchDescriptor<Transaction>())
    }

    private func contributions(_ context: ModelContext) throws -> [SavingsContribution] {
        try context.fetch(FetchDescriptor<SavingsContribution>())
    }

    @Test func undoMakesTheDateDueAgainAndGivesTheGoalItsMoneyBack() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let cost = try manualCost("Versicherung", amount: 120, in: context)
        let goal = SavingsGoal(name: "Versicherung", targetAmount: 120, fixedCost: cost)
        context.insert(goal)
        context.insert(SavingsContribution(amount: 70, date: day(2025, 12, 1), goal: goal))
        try context.save()

        let item = try #require(try due(cost, context, through: day(2026, 1, 15)).first)
        let id = try #require(try repository.book(item, savingsGoals: [goal]))
        #expect(goal.savedAmount(asOf: day(2026, 1, 15)) == 0)
        #expect(try due(cost, context, through: day(2026, 1, 15)).isEmpty)

        try repository.undoBookings([id])

        #expect(try transactions(context).isEmpty)
        #expect(try contributions(context).map(\.amount) == [70])
        #expect(goal.savedAmount(asOf: day(2026, 1, 15)) == 70)
        // Not skipped: it is due like before.
        #expect(cost.skippedOccurrences.isEmpty)
        #expect(try due(cost, context, through: day(2026, 1, 15)).map(\.id) == [item.id])

        // Booked again it is the same booking with the same coverage.
        let again = try #require(try repository.book(item, savingsGoals: [goal]))
        #expect(again == id)
        #expect(try transactions(context).map(\.savingsGoalCoveredAmount) == [70])
        #expect(try contributions(context).count == 2)
        withExtendedLifetime(container) {}
    }

    @Test func undoOpensAPaidOffPlanAgain() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let cost = try manualCost("Sofa", amount: 100, in: context)
        cost.installmentTotal = 150
        try context.save()

        let open = try due(cost, context, through: day(2026, 3, 1))
        #expect(open.map(\.amount) == [100, 50])
        let ids = try open.compactMap { try repository.book($0, savingsGoals: []) }
        #expect(ids.count == 2)
        #expect(InstallmentSchedule(cost, transactions: try transactions(context))?.isPaidOff == true)
        let effective = cost.configurationEffectiveDate

        // Only the last rate is taken back.
        try repository.undoBookings([ids[1]])

        let plan = try #require(InstallmentSchedule(cost, transactions: try transactions(context)))
        #expect(plan.isPaidOff == false)
        #expect(plan.open == 50)
        #expect(cost.configurationEffectiveDate == effective)
        #expect(try due(cost, context, through: day(2026, 3, 1)).map(\.amount) == [50])
        withExtendedLifetime(container) {}
    }

    @Test func undoLeavesAutomaticAndUnknownBookingsAlone() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let cost = FixedCost(title: "Miete", amount: 850, anchorDate: day(2026, 1, 1), dayOfMonth: 1)
        context.insert(cost)
        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [cost], savingsGoals: [], transactions: [], modelContext: context,
            through: day(2026, 1, 2)
        )
        let booked = try transactions(context)
        #expect(booked.count == 1)

        try repository.undoBookings(booked.map(\.id) + [UUID()])

        #expect(try transactions(context).count == 1)
        withExtendedLifetime(container) {}
    }

    @Test func bookingAgainWhatIsBookedOffersNothing() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let cost = try manualCost("Strom", amount: 60, in: context)
        let item = try #require(try due(cost, context, through: day(2026, 1, 2)).first)

        #expect(try repository.book(item, savingsGoals: []) != nil)
        #expect(try repository.book(item, savingsGoals: []) == nil)
        withExtendedLifetime(container) {}
    }

    // MARK: - Abgleich

    /// The rent of the filled area, booked by hand, half of it from the goal.
    private func syncedDevice() async throws -> (FakeSyncServer, FakeDevice, FixedCostDueItem, SavingsGoal) {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        let cost = try #require(try device.all(FixedCost.self).first)
        cost.automaticBooking = false
        cost.anchorDate = day(2026, 1, 1)
        cost.configurationEffectiveDate = cost.anchorDate
        cost.dayOfMonth = 1
        try await device.sync()
        let goal = try #require(try device.all(SavingsGoal.self).first)
        // Today's contribution of the filled area has to be there on that day.
        let item = FixedCostDueItem(fixedCost: cost, dueDate: Calendar.autoupdatingCurrent.startOfDay(for: .now))
        return (server, device, item, goal)
    }

    private func alive(_ table: SyncTable, _ server: FakeSyncServer, id: UUID) -> Bool {
        guard let row = server.tables[table]?[SyncFormat.key(id)] else { return false }
        return row.string("deleted_at") == nil
    }

    @Test func undoneBookingStaysDeletedAndBookingAgainIsNotDoubled() async throws {
        let (server, first, item, goal) = try await syncedDevice()
        let repository = SwiftDataFixedCostRepository(modelContext: first.context)
        let second = try FakeDevice(server: server)

        let id = try #require(try repository.book(item, savingsGoals: [goal]))
        let redemption = try #require(try first.all(Transaction.self).first { $0.id == id }?.savingsContributionID)
        try await first.sync()
        try await second.sync()
        #expect(try second.all(Transaction.self).contains { $0.id == id })

        try repository.undoBookings([id])
        try await first.sync()
        #expect(!alive(.transactions, server, id: id))
        #expect(!alive(.contributions, server, id: redemption))
        // Neither device brings it back.
        try await second.sync()
        try await first.sync()
        for device in [first, second] {
            #expect(try !device.all(Transaction.self).contains { $0.id == id })
            #expect(try !device.all(SavingsContribution.self).contains { $0.id == redemption })
        }

        let again = try #require(try repository.book(item, savingsGoals: [goal]))
        #expect(again == id)
        try await first.sync()
        try await second.sync()
        #expect(alive(.transactions, server, id: id))
        #expect(alive(.contributions, server, id: redemption))
        for device in [first, second] {
            #expect(try device.all(Transaction.self).filter { $0.fixedCostID == item.fixedCost.id }.count == 1)
            #expect(try device.all(SavingsContribution.self).filter { $0.id == redemption }.count == 1)
        }
    }

    @Test func undoBeforeTheNextSyncSendsNothing() async throws {
        let (server, device, item, goal) = try await syncedDevice()
        let repository = SwiftDataFixedCostRepository(modelContext: device.context)

        let id = try #require(try repository.book(item, savingsGoals: [goal]))
        try repository.undoBookings([id])
        let report = try await device.sync()

        #expect(report.uploaded == 0 && report.deletedRemotely == 0)
        #expect(server.tables[.transactions]?[SyncFormat.key(id)] == nil)
    }

    // MARK: - Angebot

    private func item(_ title: String) -> FixedCostDueItem {
        FixedCostDueItem(fixedCost: FixedCost(title: title, amount: 10), dueDate: day(2026, 1, 1))
    }

    @Test func offerNamesOneBookingAndCountsSeveral() {
        let undo = BookingUndo(staysOpen: { true })
        let single = UUID()
        undo.offer([(single, item("Miete"))])
        #expect(undo.offer?.transactionIDs == [single])
        #expect(undo.offer?.message.contains("Miete") == true)

        undo.offer([(UUID(), item("Miete")), (UUID(), item("Strom"))])
        #expect(undo.offer?.transactionIDs.count == 2)
        #expect(undo.offer?.message.contains("2") == true)

        undo.offer([])
        #expect(undo.offer?.transactionIDs.count == 2)
        undo.dismiss()
        #expect(undo.offer == nil)
    }

    @Test func offerExpires() async throws {
        let undo = BookingUndo(duration: .milliseconds(20), staysOpen: { false })
        undo.offer([(UUID(), item("Miete"))])
        #expect(undo.offer != nil)
        for _ in 0..<200 where undo.offer != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(undo.offer == nil)
    }
}
