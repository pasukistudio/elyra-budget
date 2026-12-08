import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// A → B → A with "Daten übernehmen" where B already has a "Persönlich" of its
/// own: the copy joins that area, and the way back must still be known (#353).
@MainActor
extension ElyraBudgetTests {
    /// One phone that moves between two accounts of one server.
    @MainActor
    final class Wechsel {
        let server = FakeSyncServer()
        let phone: FakeDevice
        let origins = CopyOrigins(url: URL.temporaryDirectory.appending(path: "copies-\(UUID().uuidString).json"))
        let users = ["a": UUID(), "b": UUID()]
        var states: [String: SyncState] = [:]
        var owner = "a"

        init() throws {
            server.separateAccounts = true
            phone = try FakeDevice(server: server)
            phone.origins = origins
        }

        func sync() async throws {
            server.account = owner
            phone.account = users[owner]
            phone.state = states[owner] ?? SyncState()
            let report = try await phone.sync()
            #expect(report.problems.isEmpty, "\(report.problems)")
            states[owner] = phone.state
        }

        private func areas(of states: some Sequence<SyncState>) -> Set<UUID> {
            Set(states.flatMap { $0.households.keys.compactMap(UUID.init(uuidString:)) })
        }

        /// Whether signing in to `account` now would ask what to do.
        func asks(_ account: String) throws -> Bool {
            !AccountTakeover.foreignAreas(
                local: Set(try phone.all(BudgetGroup.self).map(\.id)),
                others: areas(of: states.filter { $0.key != account }.values),
                own: areas(of: [states[account] ?? SyncState()])
            ).isEmpty
        }

        struct Beendet: Error {}

        /// As `AccountTakeoverView.keepData` does. `thenSync` false: the first
        /// sync never happens. `interrupted`: the app ends after the IDs
        /// changed and before the takeover is done.
        func take(into account: String, thenSync: Bool = true, interrupted: Bool = false) async throws {
            server.account = account
            let user = try #require(users[account])
            let remote = Set(try await server.householdIDs())
            let others = areas(of: states.filter { $0.key != account }.values)
            let shared = try await server.sharedHouseholdIDs()
            var memory = states[account] ?? SyncState()
            do {
                try AccountTakeover.keepData(
                    phone.context, user: user, foreign: others.subtracting(remote), knownAreas: remote, shared: shared, memory: memory,
                    saveMemory: { memory = $0; self.states[account] = $0 },
                    defaults: UserDefaults(suiteName: "Wechsel-\(UUID().uuidString)")!, origins: origins
                ) { if interrupted { throw Beendet() } }
            } catch is Beendet {
                return
            }
            states[account] = AccountTakeover.forgetting(memory, missingFrom: Set(try phone.all(BudgetGroup.self).map(\.id)))
            owner = account
            if thenSync { try await sync() }
        }

        /// Titles and names of what the account has on the server, deleted ones not.
        func live(_ account: String, _ table: SyncTable) async throws -> [String] {
            server.account = account
            let areas = Set(try await server.householdIDs().map(SyncFormat.key))
            return (server.tables[table] ?? [:]).values
                .filter { areas.contains($0.string(table.householdColumn) ?? "") && $0.string("deleted_at") == nil }
                .map { $0.string("title") ?? $0.string("name") ?? "" }
                .sorted()
        }

        func count(_ account: String) async throws -> [SyncTable: Int] {
            var result: [SyncTable: Int] = [:]
            for table in SyncTable.allCases { result[table] = try await live(account, table).count }
            return result
        }
    }

    private func fillPersonal(_ device: FakeDevice, budget name: String, booking: String) throws {
        let group = BudgetGroup(name: "Persönlich")
        device.context.insert(group)
        let budget = Budget(name: name, limit: 100, group: group)
        device.context.insert(budget)
        device.context.insert(Transaction(title: booking, amount: 5, budget: budget, group: group))
        try device.context.save()
    }

    /// B has its own "Persönlich" with one budget and booking; the phone is
    /// signed in to A with one of everything.
    private func zweiKonten() async throws -> Wechsel {
        let w = try Wechsel()
        w.server.account = "b"
        let other = try FakeDevice(server: w.server)
        try fillPersonal(other, budget: "Freizeit", booking: "Kino")
        try await other.sync()

        try fillPersonal(w.phone, budget: "Essen", booking: "Brot")
        let group = try #require(w.phone.all(BudgetGroup.self).first)
        let budget = try #require(w.phone.all(Budget.self).first)
        let cost = FixedCost(title: "Miete", amount: 700, budget: budget, group: group)
        w.phone.context.insert(cost)
        let goal = SavingsGoal(name: "Urlaub", targetAmount: 1_200, fixedCost: cost, group: group)
        w.phone.context.insert(goal)
        w.phone.context.insert(SavingsContribution(amount: 50, goal: goal))
        w.phone.context.insert(BudgetGroupMonthlyAllocation(monthStart: .now, amount: 900, group: group))
        try w.phone.context.save()
        try await w.sync()
        return w
    }

    private func book(_ title: String, on device: FakeDevice) throws {
        let group = try #require(device.all(BudgetGroup.self).first)
        device.context.insert(Transaction(title: title, amount: 2, budget: nil, group: group))
        try device.context.save()
    }

    @Test func backFromAnAccountWithItsOwnPersonalAreaNothingIsDoubled() async throws {
        let w = try await zweiKonten()
        let before = try await w.count("a")
        try await w.take(into: "b")
        try await w.take(into: "a")
        // B's entries are on the phone and come along; A's stay single.
        #expect(try await w.live("a", .transactions) == ["Brot", "Kino"])
        #expect(try await w.live("a", .budgets) == ["Essen", "Freizeit"])
        var expected = before
        expected[.transactions] = 2
        expected[.budgets] = 2
        #expect(try await w.count("a") == expected)
        #expect(try w.phone.all(BudgetGroup.self).count == 1)
        #expect(try w.phone.all(Transaction.self).count == 2)
    }

    @Test func switchingBackAndForthSeveralTimesKeepsEveryEntryOnce() async throws {
        let w = try await zweiKonten()
        try await w.take(into: "b")
        try book("Tee", on: w.phone)
        try await w.sync()
        try await w.take(into: "a")
        try book("Saft", on: w.phone)
        try await w.sync()
        let a = try await w.count("a")
        try await w.take(into: "b")
        let b = try await w.count("b")
        try await w.take(into: "a")
        try await w.take(into: "b")
        try await w.take(into: "a")

        let all = ["Brot", "Kino", "Saft", "Tee"]
        for account in ["a", "b"] {
            #expect(try await w.live(account, .transactions) == all)
            #expect(try await w.live(account, .budgets) == ["Essen", "Freizeit"])
            #expect(try await w.live(account, .households) == ["Persönlich"])
            #expect(try await w.live(account, .fixedCosts) == ["Miete"])
            #expect(try await w.live(account, .savingsGoals) == ["Urlaub"])
            #expect(try await w.count(account)[.contributions] == 1)
            #expect(try await w.count(account)[.allocations] == 1)
        }
        #expect(try await w.count("a") == a)
        #expect(try await w.count("b") == b)
        #expect(try w.phone.all(Transaction.self).count == 4)
    }

    private func amount(_ title: String, _ account: String, _ w: Wechsel) async throws -> Decimal? {
        w.server.account = account
        let areas = Set(try await w.server.householdIDs().map(SyncFormat.key))
        return (w.server.tables[.transactions] ?? [:]).values
            .first { areas.contains($0.string("household_id") ?? "") && $0.string("title") == title }?
            .decimal("amount")
    }

    /// As on Android: through B's own "Persönlich" the first account's version
    /// of a booking wins, the change stays in B.
    @Test func aBookingChangedInTheOtherPersonalAreaKeepsTheFirstAccountsValue() async throws {
        let w = try await zweiKonten()
        try await w.take(into: "b")
        let booking = try #require(w.phone.all(Transaction.self).first { $0.title == "Brot" })
        booking.amount = 99
        try w.phone.context.save()
        try await w.sync()
        try await w.take(into: "a")
        #expect(try await amount("Brot", "a", w) == 5)
        #expect(try await amount("Brot", "b", w) == 99)
    }

    @Test func switchingOnBeforeTheFirstSyncStillAsks() async throws {
        let w = try await zweiKonten()
        try await w.take(into: "b")
        // Offline or ended right after the takeover back to A.
        try await w.take(into: "a", thenSync: false)
        #expect(try w.asks("b"))
        try await w.take(into: "b")
        #expect(try await w.live("b", .transactions) == ["Brot", "Kino"])
        #expect(try await w.live("b", .households) == ["Persönlich"])
        #expect(try w.phone.all(BudgetGroup.self).count == 1)
    }

    @Test func aFirstSyncThatGetsNoRowsKeepsTheAreaInMind() async throws {
        let w = try await zweiKonten()
        try await w.take(into: "b")
        try await w.take(into: "a", thenSync: false)
        w.server.account = "a"
        w.phone.state = try #require(w.states["a"])
        w.server.failDownloads = true
        let report = try await w.phone.sync()
        w.server.failDownloads = false
        w.states["a"] = w.phone.state
        #expect(!report.problems.isEmpty)
        #expect(try w.asks("b"))
        // The next sync with A still takes the account's rows first.
        try await w.sync()
        #expect(try await w.live("a", .transactions) == ["Brot", "Kino"])
        #expect(try await w.live("a", .households) == ["Persönlich"])
    }

    @Test func anInterruptedTakeoverStillTakesTheAccountsRowsFirst() async throws {
        let w = try await zweiKonten()
        try await w.take(into: "b")
        let booking = try #require(w.phone.all(Transaction.self).first { $0.title == "Brot" })
        booking.amount = 99
        try w.phone.context.save()
        try await w.sync()
        try await w.take(into: "a", interrupted: true)
        try await w.take(into: "a")
        #expect(try await amount("Brot", "a", w) == 5)
        #expect(try await w.live("a", .transactions) == ["Brot", "Kino"])
    }

    /// B had no area of its own: the device is what counts.
    @Test func entriesAddedAndChangedInAnEmptyAccountComeBack() async throws {
        let w = try Wechsel()
        try fillPersonal(w.phone, budget: "Essen", booking: "Brot")
        try await w.sync()
        try await w.take(into: "b")
        try book("Tee", on: w.phone)
        let booking = try #require(w.phone.all(Transaction.self).first { $0.title == "Brot" })
        booking.amount = 99
        try w.phone.context.save()
        try await w.sync()
        try await w.take(into: "a")
        #expect(try await w.live("a", .transactions) == ["Brot", "Tee"])
        #expect(try await amount("Brot", "a", w) == 99)
        try await w.take(into: "b")
        #expect(try await w.live("b", .transactions) == ["Brot", "Tee"])
    }
}
