import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Earlier months keep the limit a budget had (#502).
@MainActor
struct LimitverlaufTests {
    private let calendar = Calendar.autoupdatingCurrent

    private func month(_ offset: Int) -> Date {
        let start = calendar.dateInterval(of: .month, for: .now)!.start
        return calendar.date(byAdding: .month, value: offset, to: start)!.addingTimeInterval(12 * 3600)
    }

    private func number(_ offset: Int) -> Int { BudgetLimits.monthNumber(month(offset)) }

    private func limits(_ budget: Budget, _ offsets: [Int] = [-2, -1, 0, 1]) -> [Decimal] {
        offsets.map { budget.limit(in: month($0)) }
    }

    private func draft(_ limit: Decimal, name: String = "Essen", group: BudgetGroup?) -> BudgetDraft {
        BudgetDraft(
            name: name, iconName: "cart.fill", iconColorHex: "#FF9500", limit: limit,
            includesFixedCosts: true, group: group
        )
    }

    /// A device with one area and one budget of 100 from before the history.
    private func device(_ server: FakeSyncServer) throws -> (FakeDevice, Budget) {
        let device = try FakeDevice(server: server)
        let group = BudgetGroup(name: "Haushalt")
        let budget = Budget(name: "Essen", limit: 100, group: group)
        device.context.insert(group)
        device.context.insert(budget)
        try device.context.save()
        return (device, budget)
    }

    private func copy(of budget: Budget, on device: FakeDevice) throws -> Budget {
        let id = budget.id
        return try #require(device.context.fetch(FetchDescriptor<Budget>()).first { $0.id == id })
    }

    private func serverHistory(_ budget: Budget, _ server: FakeSyncServer) -> String {
        server.tables[.budgets]?[SyncFormat.key(budget.id)]?.string("limit_history") ?? ""
    }

    /// What an app without the history sends.
    private func oldAppSets(_ limit: Decimal, _ budget: Budget, _ server: FakeSyncServer) async throws {
        var row = try #require(server.tables[.budgets]?[SyncFormat.key(budget.id)])
        for column in ["limit_history", "change_seq", "updated_at", "deleted_at", "archived_at"] { row[column] = nil }
        row["spending_limit"] = .number(limit)
        try await server.upsert([row], into: .budgets)
    }

    // MARK: Auf dem Gerät

    @Test func aNewLimitLeavesEarlierMonthsAlone() throws {
        let (device, budget) = try device(FakeSyncServer())
        let group = try #require(budget.group)
        let repository = SwiftDataBudgetRepository(modelContext: device.context)
        func planned(_ offset: Int) -> Decimal {
            BudgetPlanFigures.monthlyBudget(of: group, budgets: [budget], month: month(offset))
        }

        try repository.save(draft(150, group: group), to: budget)
        #expect(limits(budget) == [100, 100, 150, 150])
        #expect([planned(-1), planned(0)] == [100, 150])
        #expect(MonthlyBudgetStatus.of(budget, spent: 120, month: month(-1), settings: nil) == .exceeded)
        #expect(MonthlyBudgetStatus.of(budget, spent: 120, settings: nil) != .exceeded)
        #expect(
            BudgetMonthAmount.history(budget: budget, transactions: [], endingAt: month(0), count: 2).map(\.limit)
                == [100, 150]
        )

        // Again in the same month, and back.
        try repository.save(draft(180, group: group), to: budget)
        try repository.save(draft(100, group: group), to: budget)
        #expect(limits(budget) == [100, 100, 100, 100])

        // Other changes record nothing.
        let history = budget.limitHistory
        try repository.save(draft(100, name: "Lebensmittel", group: group), to: budget)
        #expect(budget.limitHistory == history)
    }

    @Test func aNewBudgetDoesNotCountForEarlierMonths() throws {
        let (device, old) = try device(FakeSyncServer())
        let group = try #require(old.group)
        try SwiftDataBudgetRepository(modelContext: device.context).save(draft(80, name: "Neu", group: group), to: nil)
        let all = try device.context.fetch(FetchDescriptor<Budget>())
        let new = try #require(all.first { $0.name == "Neu" })
        func planned(_ offset: Int) -> Decimal {
            BudgetPlanFigures.monthlyBudget(of: group, budgets: all, month: month(offset))
        }

        #expect(!new.countsTowardsLimit(in: month(-1)))
        #expect(new.countsTowardsLimit(in: month(0)))
        #expect([planned(-1), planned(0)] == [100, 180])

        // A booking moved to an earlier month shows the budget there, without
        // raising what that month had.
        device.context.insert(Transaction(title: "Markt", amount: 5, date: month(-1), budget: new))
        #expect(new.countsTowardsLimit(in: month(-1)))
        #expect(planned(-1) == 100)
    }

    @Test func historiesAreJoined() {
        typealias L = BudgetLimits
        #expect(L.merged(server: "", local: "0:100;24000:150") == "0:100;24000:150")
        #expect(L.merged(server: "0:100;24000:150", local: "") == "0:100;24000:150")
        // The server only saw the second change.
        #expect(L.merged(server: "0:150;24002:200", local: "0:100;24000:150;24002:200") == "0:100;24000:150;24002:200")
        // We only heard of the change later.
        #expect(L.merged(server: "0:100;24000:150", local: "0:100;24001:150") == "0:100;24000:150")
        // The same month: the server counts.
        #expect(L.merged(server: "0:100;24000:100", local: "0:100;24000:150") == "0:100;24000:100")
        // Made in 24000, which the server did not know.
        #expect(L.merged(server: "0:50;24001:80", local: "24000:50") == "24000:50;24001:80")
        // Made in 24000 here. The first history never arrived, so the server
        // took the budget for an old one when it changed; also in its December.
        #expect(L.merged(server: "0:80;24000:90", local: "24000:90") == "24000:90")
        #expect(L.merged(server: "24000:90", local: "0:80;24000:90") == "24000:90")
        #expect(L.merged(server: "0:80;23999:90", local: "24000:90") == "23999:90")
        // Two old histories with the same first change: the server counts.
        #expect(L.merged(server: "0:80;24000:90", local: "0:70;24000:90") == "0:80;24000:90")
        #expect(L.recording(Decimal(string: "12.5")!, instead: 7, month: 24000, in: "") == "0:7;24000:12.5")
        #expect(L.entries(in: "x;1:2;3").count == 1)
    }

    // MARK: Abgleich

    @Test func theHistoryReachesOtherDevicesAndTheBackup() async throws {
        let server = FakeSyncServer()
        let (first, budget) = try device(server)
        try await first.sync()
        let second = try FakeDevice(server: server)
        try await second.sync()

        budget.changeLimit(to: 120, on: month(-1))
        budget.changeLimit(to: 150)
        #expect(limits(budget) == [100, 120, 150, 150])
        for device in [first, second, first, second] { _ = try await device.sync() }

        #expect(serverHistory(budget, server) == "0:100;\(number(-1)):120;\(number(0)):150")
        #expect(limits(try copy(of: budget, on: second)) == [100, 120, 150, 150])

        let writes = server.limitHistoryWrites
        let uploads = server.uploads
        for device in [first, second, first] { _ = try await device.sync() }
        #expect(server.limitHistoryWrites == writes, "nothing goes back and forth")
        #expect(server.uploads == uploads)

        let data = try ElyraBudgetBackupService.exportData(from: first.context)
        let third = try FakeDevice(server: FakeSyncServer())
        try ElyraBudgetBackupService.importData(data, into: third.context)
        #expect(limits(try copy(of: budget, on: third)) == [100, 120, 150, 150])
    }

    /// A server without the column: everything else goes on, nothing is lost,
    /// and the history arrives once the column is there.
    @Test func aServerWithoutTheColumnGetsTheHistoryLater() async throws {
        let server = FakeSyncServer()
        server.supportsLimitHistory = false
        let (first, budget) = try device(server)
        try await first.sync()
        budget.changeLimit(to: 120, on: month(-1))
        budget.changeLimit(to: 150)
        budget.name = "Lebensmittel"

        let report = try await first.sync()
        #expect(report.problems.isEmpty)
        let row = try #require(server.tables[.budgets]?[SyncFormat.key(budget.id)])
        #expect(row.string("name") == "Lebensmittel")
        #expect(row.decimal("spending_limit") == 150)
        #expect(row["limit_history"] == nil)

        // The other device sees the change and keeps the old limit by itself.
        let second = try FakeDevice(server: server)
        try await second.sync()
        budget.changeLimit(to: 170)
        try await first.sync()
        try await second.sync()
        #expect(limits(budget) == [100, 120, 170, 170])

        // Not asked at every sync.
        let requests = server.limitHistoryRequests
        try await first.sync()
        #expect(server.limitHistoryRequests == requests)

        // The column arrives; nothing changes here in the meantime.
        server.supportsLimitHistory = true
        server.time = server.time.addingTimeInterval(4_000)
        try await first.sync(localChanges: false)
        #expect(serverHistory(budget, server) == "0:100;\(number(-1)):120;\(number(0)):170")
        try await second.sync()
        #expect(limits(try copy(of: budget, on: second)) == [100, 120, 170, 170])
    }

    @Test func anOlderAppNeitherDeletesNorBreaksTheHistory() async throws {
        let server = FakeSyncServer()
        let (first, budget) = try device(server)
        budget.changeLimit(to: 120, on: month(-1))
        try await first.sync()
        #expect(serverHistory(budget, server) == "0:100;\(number(-1)):120")

        try await oldAppSets(120, budget, server)
        #expect(serverHistory(budget, server) == "0:100;\(number(-1)):120")
        try await oldAppSets(200, budget, server)
        try await first.sync()
        #expect(budget.limit == 200)
        #expect(limits(budget) == [100, 120, 200, 200])
    }

    /// The server knows since when; a device that hears of it late takes that.
    @Test func aChangeByAnOlderAppCountsFromItsMonth() async throws {
        let server = FakeSyncServer()
        let (first, budget) = try device(server)
        try await first.sync()
        server.limitMonth = number(-1)
        try await oldAppSets(200, budget, server)
        try await first.sync()
        #expect(limits(budget) == [100, 200, 200, 200])
    }

    @Test func aPausedAreaIsLeftAlone() async throws {
        let server = FakeSyncServer()
        let (first, budget) = try device(server)
        try await first.sync()
        let key = SyncFormat.key(try #require(budget.group).id)
        budget.changeLimit(to: 150)
        server.paused = [key]
        let report = try await first.sync()
        #expect(report.problems.isEmpty)
        #expect(server.limitHistoryWrites == 0)

        server.paused = []
        try await first.sync()
        #expect(serverHistory(budget, server) == "0:100;\(number(0)):150")
    }

    /// The history is no change of the budget: what someone else changed
    /// without a connection before must not lose against it.
    @Test func theHistoryDoesNotBeatAChangeMadeOffline() async throws {
        let server = FakeSyncServer()
        server.supportsLimitHistory = false
        let (first, budget) = try device(server)
        budget.changeLimit(to: 120, on: month(-1))
        try await first.sync()
        let second = try FakeDevice(server: server)
        try await second.sync()

        let other = try copy(of: budget, on: second)
        other.name = "Lebensmittel"
        server.offline = true
        _ = try? await second.sync()
        server.offline = false
        server.supportsLimitHistory = true
        server.time = server.time.addingTimeInterval(4_000)
        try await first.sync()
        #expect(server.limitHistoryWrites == 1)
        try await second.sync()
        #expect(server.tables[.budgets]?[SyncFormat.key(budget.id)]?.string("name") == "Lebensmittel")
    }

    /// The server empties deleted rows after a while. The zero it left is not
    /// a limit the budget ever had.
    @Test(arguments: [false, true])
    func aBackupBringsBackAnEmptiedBudgetWithItsLimits(hasHistory: Bool) async throws {
        let server = FakeSyncServer()
        let (first, budget) = try device(server)
        if hasHistory { budget.changeLimit(to: 120, on: month(-1)) }
        try await first.sync()
        let expected: [Decimal] = hasHistory ? [100, 120, 120, 120] : [100, 100, 100, 100]
        let id = budget.id
        let key = SyncFormat.key(id)
        let data = try ElyraBudgetBackupService.exportData(from: first.context)
        first.context.delete(budget)
        try await first.sync()
        #expect(server.tables[.budgets]?[key]?.isDeleted == true)
        server.tables[.budgets]?[key]?["name"] = .string("")
        server.tables[.budgets]?[key]?["spending_limit"] = .number(0)
        server.tables[.budgets]?[key]?["limit_history"] = .string("")

        let areas = try SyncEngine.areaKeys(in: first.context)
        try ElyraBudgetBackupService.importData(data, into: first.context)
        first.state.noteImport(try SyncEngine.rowKeys(in: first.context), replacing: areas, at: first.clock)
        try await first.sync()
        try await first.sync()
        #expect(server.tables[.budgets]?[key]?.isDeleted == false)
        let second = try FakeDevice(server: server)
        try await second.sync()
        for device in [first, second] {
            let restored = try #require(device.all(Budget.self).first { $0.id == id })
            #expect(limits(restored) == expected)
        }
    }

    /// The server counts Gregorian years, whatever calendar the device shows.
    @Test(arguments: [Calendar.Identifier.buddhist, .japanese, .gregorian])
    func monthsAreCountedInTheGregorianCalendar(identifier: Calendar.Identifier) throws {
        var device = Calendar(identifier: identifier)
        device.timeZone = try #require(TimeZone(identifier: "Asia/Bangkok"))
        let december = try #require(ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z"))
        let november = try #require(ISO8601DateFormatter().date(from: "2026-11-15T12:00:00Z"))
        let budget = Budget(name: "Essen", limit: 100)

        budget.changeLimit(to: 150, on: december, calendar: device)
        #expect(budget.limitHistory == "0:100;24323:150")
        #expect(budget.limit(in: november, now: december, calendar: device) == 100)
        #expect(budget.limit(in: december, now: december, calendar: device) == 150)
        #expect(BudgetLimits.exists(in: november, history: "24322:5", now: december, calendar: device))
        #expect(!BudgetLimits.exists(in: november, history: "24323:5", now: december, calendar: device))
    }

    /// The first history of a new budget got lost on the way and the limit
    /// changes in the same month: the server writes "0:80" by itself.
    @Test func aNewBudgetStaysNewIfItsFirstHistoryDidNotArrive() async throws {
        let server = FakeSyncServer()
        let (first, old) = try device(server)
        let repository = SwiftDataBudgetRepository(modelContext: first.context)
        try repository.save(draft(80, name: "Neu", group: old.group), to: nil)
        let new = try #require(first.all(Budget.self).first { $0.name == "Neu" })
        try await first.sync()
        server.tables[.budgets]?[SyncFormat.key(new.id)]?["limit_history"] = .string("")

        try repository.save(draft(90, name: "Neu", group: old.group), to: new)
        try await first.sync()
        let second = try FakeDevice(server: server)
        try await second.sync()

        #expect(serverHistory(new, server) == "\(number(0)):90")
        for budget in [new, try copy(of: new, on: second)] {
            #expect(!budget.countsTowardsLimit(in: month(-1)))
            #expect(limits(budget) == [0, 0, 90, 90])
        }
    }
}

/// The server counts the month in its own time zone (#538).
@MainActor
struct LimitverlaufZeitzoneTests {
    private func month(_ offset: Int) -> Date {
        let calendar = Calendar.autoupdatingCurrent
        let start = calendar.dateInterval(of: .month, for: .now)!.start
        return calendar.date(byAdding: .month, value: offset, to: start)!.addingTimeInterval(12 * 3600)
    }

    /// East of the server a new month has begun here and not yet there.
    @Test(arguments: [false, true])
    func aNewLimitStaysInTheMonthOfTheDevice(hadEntry: Bool) async throws {
        let server = FakeSyncServer()
        server.limitMonth = BudgetLimits.monthNumber(month(-1))
        let device = try FakeDevice(server: server)
        let group = BudgetGroup(name: "Haushalt")
        let budget = Budget(name: "Essen", limit: 100, group: group)
        if hadEntry {
            budget.limit = 120
            budget.limitHistory = "0:100;\(BudgetLimits.monthNumber(month(-1))):120"
        }
        device.context.insert(group)
        device.context.insert(budget)
        try await device.sync()
        try await device.sync()
        let before = hadEntry ? Decimal(120) : 100

        budget.changeLimit(to: 150)
        try await device.sync()
        try await device.sync()

        #expect(budget.limit(in: month(-1)) == before)
        #expect(budget.limit(in: month(0)) == 150)
        let other = try FakeDevice(server: server)
        try await other.sync()
        let copy = try #require(other.all(Budget.self).first)
        #expect(copy.limit(in: month(-1)) == before)
        #expect(copy.limit == 150)
    }
}
