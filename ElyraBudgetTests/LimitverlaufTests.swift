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

    private func number(_ offset: Int) -> Int { BudgetPauses.monthNumber(of: month(offset)) }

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
}
