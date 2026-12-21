import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// A → B → A with 1.6.2 or 1.6.3: what existed before got its IDs back, what
/// was made in B kept IDs the server holds for B's area (#357).
@MainActor
extension ElyraBudgetTests {
    private struct Stuck {
        var device: FakeDevice
        var server: FakeSyncServer
        var stateA: SyncState
        var stateB: SyncState
        var area: UUID
        /// What B holds, as it was before coming back.
        var inB: [SyncTable: [String: SyncRow]]
    }

    nonisolated private static let day = Date(timeIntervalSince1970: 1_796_000_000)

    private func scratch() -> CopyOrigins {
        CopyOrigins(url: URL.temporaryDirectory.appending(path: "copies-\(UUID().uuidString).json"))
    }

    private func rowsOfB(_ server: FakeSyncServer, area: UUID) -> [SyncTable: [String: SyncRow]] {
        var result: [SyncTable: [String: SyncRow]] = [:]
        for table in SyncTable.allCases {
            result[table] = (server.tables[table] ?? [:]).filter {
                $0.value.string(table.householdColumn) != SyncFormat.key(area)
            }
        }
        return result
    }

    private func booking(
        of cost: FixedCost, title: String, budget: Budget?, group: BudgetGroup, in context: ModelContext,
        day: Date = Self.day
    ) {
        let item = Transaction(title: title, amount: cost.amount, budget: budget, group: group)
        item.fixedCostID = cost.id
        item.fixedCostOccurrenceDate = day
        item.fixedCostBookingAutomatic = true
        item.id = DeterministicID.uuid(
            for: "fixedcost-booking|" + FixedCostScheduler.marker(for: cost.id, date: day)
        )
        context.insert(item)
    }

    /// What 1.6.3 did on the way back: only entries with a known original got
    /// their IDs back.
    private func returnAsOldVersion(_ context: ModelContext, origins: CopyOrigins) throws {
        var back: [UUID: UUID] = [:]
        for (key, copy) in origins.load() {
            if let original = key.split(separator: "|").last.flatMap({ UUID(uuidString: String($0)) }) {
                back[copy] = original
            }
        }
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>())
        try AccountCopy.apply(
            back, groups: groups,
            transactions: try context.fetch(FetchDescriptor<Transaction>()),
            contributions: try context.fetch(FetchDescriptor<SavingsContribution>()),
            in: context,
            defaults: UserDefaults(suiteName: "FremdeIDs-\(UUID().uuidString)")!
        )
    }

    /// `inA` runs after the first sync of A, so a second member can be added.
    private func stuck(inA: (FakeSyncServer, UUID) async throws -> Void = { _, _ in }) async throws -> Stuck {
        let origins = scratch()
        let server = FakeSyncServer()
        server.separateAccounts = true
        server.account = "a"
        let device = try FakeDevice(server: server)
        device.origins = origins
        device.account = UUID()
        try device.fill()
        try await device.sync()
        let stateA = device.state
        let area = try #require(device.all(BudgetGroup.self).first).id
        try await inA(server, area)

        server.account = "b"
        device.state = SyncState()
        let userB = UUID()
        try AccountTakeover.keepData(
            device.context, user: userB, foreign: [area], knownAreas: [],
            defaults: UserDefaults(suiteName: "FremdeIDs-\(UUID().uuidString)")!, origins: origins
        ) {}
        try await device.sync()

        // Made while signed in with B: one of every kind.
        let context = device.context
        let group = try #require(device.all(BudgetGroup.self).first)
        let rent = try #require(device.all(FixedCost.self).first)
        booking(of: rent, title: "Miete in B", budget: nil, group: group, in: context)
        let budget = Budget(name: "Neu in B", limit: 50, group: group)
        context.insert(budget)
        let receipt = Transaction(title: "Beleg in B", amount: 12, budget: budget, group: group)
        receipt.receiptData = Data([0xFF, 0xD8, 0x01])
        receipt.receiptFilename = "beleg.jpg"
        context.insert(receipt)
        let cost = FixedCost(title: "Strom", amount: 60, budget: budget, group: group)
        context.insert(cost)
        booking(of: cost, title: "Strom gebucht", budget: budget, group: group, in: context)
        let plan = FixedCost(title: "Sofa", amount: 40, budget: budget, group: group)
        plan.installmentTotal = 400
        context.insert(plan)
        let goal = SavingsGoal(name: "Rad", targetAmount: 500, fixedCost: cost, group: group)
        context.insert(goal)
        context.insert(SavingsContribution(amount: 20, goal: goal))
        group.roundUpReserveID = goal.id
        try await device.sync()
        let stateB = device.state
        let inB = rowsOfB(server, area: area)

        server.account = "a"
        device.state = stateA
        device.account = UUID()
        device.otherStates = [stateB]
        try returnAsOldVersion(context, origins: origins)
        return Stuck(device: device, server: server, stateA: stateA, stateB: stateB, area: area, inB: inB)
    }

    private func titles(_ server: FakeSyncServer, _ table: SyncTable, area: UUID, column: String) -> [String] {
        (server.tables[table] ?? [:]).values
            .filter { $0.string("household_id") == SyncFormat.key(area) && !$0.isDeleted }
            .compactMap { $0.string(column) }
            .sorted()
    }

    @Test func entriesMadeInTheOtherAccountNoLongerBlockTheArea() async throws {
        let stuck = try await stuck()
        let device = stuck.device
        let before = try device.all(Transaction.self).count

        let report = try await device.sync()

        #expect(report.problems.isEmpty)
        let area = stuck.area
        let server = stuck.server
        #expect(titles(server, .transactions, area: area, column: "title")
            == ["Beleg in B", "Einkauf", "Miete in B", "Strom gebucht"])
        #expect(titles(server, .budgets, area: area, column: "name") == ["Essen", "Neu in B"])
        #expect(titles(server, .fixedCosts, area: area, column: "title") == ["Miete", "Strom"])
        #expect(titles(server, .installmentPlans, area: area, column: "title") == ["Sofa"])
        #expect(titles(server, .savingsGoals, area: area, column: "name") == ["Rad", "Urlaub"])
        #expect((server.tables[.contributions] ?? [:]).values
            .filter { $0.string("household_id") == SyncFormat.key(area) }.count == 2)
        // Nothing doubled or lost here, and B is as it was.
        #expect(try device.all(Transaction.self).count == before)
        #expect(try device.all(BudgetGroup.self).count == 1)
        #expect(try device.all(Budget.self).count == 2)
        #expect(rowsOfB(server, area: area) == stuck.inB)

        // References follow the new IDs.
        let cost = try #require(device.all(FixedCost.self).first { $0.title == "Strom" })
        let booked = try #require(device.all(Transaction.self).first { $0.title == "Strom gebucht" })
        #expect(booked.fixedCostID == cost.id)
        #expect(booked.id == DeterministicID.uuid(
            for: "fixedcost-booking|" + FixedCostScheduler.marker(for: cost.id, date: Self.day)
        ))
        let rent = try #require(device.all(FixedCost.self).first { $0.title == "Miete" })
        let rentBooked = try #require(device.all(Transaction.self).first { $0.title == "Miete in B" })
        #expect(rentBooked.id == DeterministicID.uuid(
            for: "fixedcost-booking|" + FixedCostScheduler.marker(for: rent.id, date: Self.day)
        ))
        let goal = try #require(device.all(SavingsGoal.self).first { $0.name == "Rad" })
        #expect(goal.fixedCost?.id == cost.id)
        #expect(try device.all(BudgetGroup.self).first?.roundUpReserveID == goal.id)
        // The receipt went up under the new ID.
        let receipt = try #require(device.all(Transaction.self).first { $0.title == "Beleg in B" })
        #expect(stuck.server.files.keys.contains {
            $0.hasPrefix("\(SyncFormat.key(area))/\(SyncFormat.key(receipt.id))/")
        })

        // A second run changes nothing.
        let ids = Set(try device.all(Transaction.self).map(\.id))
        let again = try await device.sync()
        #expect(again.problems.isEmpty)
        #expect(Set(try device.all(Transaction.self).map(\.id)) == ids)
        #expect(try device.all(Transaction.self).count == before)
    }

    @Test func goingOnToTheSecondAccountAfterTheRepairDoesNotDuplicate() async throws {
        let stuck = try await stuck()
        let device = stuck.device
        try await device.sync()
        let stateA = device.state
        let before = try device.all(Transaction.self).count

        stuck.server.account = "b"
        let userB = UUID()
        try AccountTakeover.keepData(
            device.context, user: userB, foreign: [stuck.area],
            knownAreas: Set(stuck.stateB.households.keys.compactMap(UUID.init(uuidString:))),
            memory: stuck.stateB, saveMemory: { _ in },
            defaults: UserDefaults(suiteName: "FremdeIDs-\(UUID().uuidString)")!, origins: device.origins
        ) {}
        device.state = stuck.stateB
        device.account = userB
        device.otherStates = [stateA]
        let report = try await device.sync()

        #expect(report.problems.isEmpty)
        #expect(try device.all(Transaction.self).count == before)
        #expect(try device.all(Budget.self).count == 2)
        #expect(try device.all(FixedCost.self).count == 3)
    }

    @Test func aRefusalWithoutProofKeepsTheIDs() async throws {
        let stuck = try await stuck()
        let device = stuck.device
        // No memory of the other account: nothing says whose these IDs are.
        device.otherStates = []
        let ids = Set(try device.all(Transaction.self).map(\.id))

        let report = try await device.sync()

        #expect(!report.problems.isEmpty)
        #expect(Set(try device.all(Transaction.self).map(\.id)) == ids)
        #expect(rowsOfB(stuck.server, area: stuck.area) == stuck.inB)
    }

    @Test func anotherKindOfFailureKeepsTheIDs() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        device.account = UUID()
        try device.fill()
        try await device.sync()
        let group = try #require(device.all(BudgetGroup.self).first)
        let new = Transaction(title: "Neu", amount: 1, group: group)
        device.context.insert(new)
        let id = new.id
        // The other account knows an area the account is a member of as well.
        device.otherStates = [device.state]
        server.failUploadsOf = .transactions

        let report = try await device.sync()

        #expect(!report.problems.isEmpty)
        #expect(new.id == id)
    }

    @Test func aScheduledBookingTheAccountAlreadyHoldsIsNotBookedTwice() async throws {
        let stuck = try await stuck()
        let rent = try #require(stuck.device.all(FixedCost.self).first { $0.title == "Miete" })
        // Another device of A booked the same day meanwhile.
        let second = try FakeDevice(server: stuck.server)
        try await second.sync()
        let group = try #require(second.all(BudgetGroup.self).first)
        let there = try #require(second.all(FixedCost.self).first { $0.id == rent.id })
        booking(of: there, title: "Miete vom iPad", budget: nil, group: group, in: second.context)
        try await second.sync()

        let report = try await stuck.device.sync()

        #expect(report.problems.isEmpty)
        let rentDay = try stuck.device.all(Transaction.self).filter { $0.fixedCostID == rent.id }
        #expect(rentDay.map(\.title) == ["Miete vom iPad"])
        #expect(titles(stuck.server, .transactions, area: stuck.area, column: "title")
            == ["Beleg in B", "Einkauf", "Miete vom iPad", "Strom gebucht"])
    }

    @Test func inASharedAreaTheOthersEntriesStayAsTheyAre() async throws {
        // A second member of A's area.
        let stuck = try await stuck { server, area in
            server.members[SyncFormat.key(area)]?.insert("c")
        }
        let device = stuck.device
        // Changed in the copy before coming back, and one entry deleted there.
        let copy = try #require(device.all(Transaction.self).first { $0.title == "Einkauf" })
        copy.title = "In B geändert"
        let goal = try #require(device.all(SavingsGoal.self).first { $0.name == "Urlaub" })
        device.context.delete(goal)
        // The other member changed the same booking meanwhile.
        stuck.server.account = "c"
        let other = try FakeDevice(server: stuck.server)
        try await other.sync()
        let theirs = try #require(other.all(Transaction.self).first { $0.title == "Einkauf" })
        theirs.amount = 99
        try await other.sync()
        stuck.server.account = "a"

        let report = try await device.sync()

        #expect(report.problems.isEmpty)
        #expect(report.deletedRemotely == 0)
        #expect(titles(stuck.server, .savingsGoals, area: stuck.area, column: "name") == ["Rad", "Urlaub"])
        #expect(titles(stuck.server, .transactions, area: stuck.area, column: "title")
            == ["Beleg in B", "Einkauf", "Miete in B", "Strom gebucht"])
        let mine = try #require(device.all(Transaction.self).first { $0.title == "Einkauf" })
        #expect(mine.amount == 99)
        #expect(try device.all(SavingsGoal.self).map(\.name).sorted() == ["Rad", "Urlaub"])
        #expect(rowsOfB(stuck.server, area: stuck.area) == stuck.inB)
    }

    @Test func aDayBookedAfterComingBackFollowsTheNewIDToo() async throws {
        let stuck = try await stuck()
        let device = stuck.device
        let cost = try #require(device.all(FixedCost.self).first { $0.title == "Strom" })
        let group = try #require(device.all(BudgetGroup.self).first)
        let later = Self.day.addingTimeInterval(31 * 86_400)
        booking(of: cost, title: "Strom später", budget: cost.budget, group: group, in: device.context, day: later)

        let report = try await device.sync()

        #expect(report.problems.isEmpty)
        let item = try #require(device.all(Transaction.self).first { $0.title == "Strom später" })
        #expect(item.id == DeterministicID.uuid(
            for: "fixedcost-booking|" + FixedCostScheduler.marker(for: cost.id, date: later)
        ))
    }

    @Test func anEntryTheAccountAlreadyHoldsUnderTheNewIDKeepsItsVersion() async throws {
        let stuck = try await stuck()
        let device = stuck.device
        let account = try #require(device.account)
        let mine = try #require(device.all(Budget.self).first { $0.name == "Neu in B" })
        let new = CopyOrigins.copyID(of: mine.id, account: SyncFormat.key(account))
        // Another device repaired the same budget first and renamed it since.
        let second = try FakeDevice(server: stuck.server)
        try await second.sync()
        let group = try #require(second.all(BudgetGroup.self).first)
        let there = Budget(name: "Neu vom iPad", limit: 50, group: group)
        there.id = new
        second.context.insert(there)
        try await second.sync()

        let report = try await device.sync()

        #expect(report.problems.isEmpty)
        #expect(titles(stuck.server, .budgets, area: stuck.area, column: "name") == ["Essen", "Neu vom iPad"])
        #expect(try device.all(Budget.self).map(\.name).sorted() == ["Essen", "Neu vom iPad"])
    }
}
