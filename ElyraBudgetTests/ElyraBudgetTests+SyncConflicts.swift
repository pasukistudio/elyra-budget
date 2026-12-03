import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
@MainActor
extension ElyraBudgetTests {
    private func stamp(_ seconds: TimeInterval) -> String {
        guard case .string(let text) = SyncFormat.timestamp(Date(timeIntervalSince1970: 1_800_000_000 + seconds)) else {
            return ""
        }
        return text
    }

    @Test func syncConflictDecidesByServerVersionAndChangeTime() {
        let changed = Date(timeIntervalSince1970: 1_800_000_100)
        // The server row is newer than the change, and not what this device saw.
        #expect(SyncConflict.serverWins(base: stamp(0), server: stamp(200), changedAt: changed))
        // The change is newer than the server row.
        #expect(!SyncConflict.serverWins(base: stamp(0), server: stamp(50), changedAt: changed))
        // Nobody else touched the row, whatever the clocks say.
        #expect(!SyncConflict.serverWins(base: stamp(200), server: stamp(200), changedAt: changed))
        // Without a known earlier version or change time nothing is held back.
        #expect(!SyncConflict.serverWins(base: nil, server: stamp(200), changedAt: changed))
        #expect(!SyncConflict.serverWins(base: stamp(0), server: stamp(200), changedAt: nil))
        #expect(!SyncConflict.serverWins(base: stamp(0), server: nil, changedAt: changed))
    }

    private func syncedPair() async throws -> (FakeSyncServer, FakeDevice, FakeDevice) {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let second = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()
        try await second.sync()
        return (server, first, second)
    }

    @Test func anOlderOfflineChangeDoesNotOverwriteANewerRow() async throws {
        let (server, first, second) = try await syncedPair()
        let budget = try #require(first.all(Budget.self).first)
        let key = SyncFormat.key(budget.id)

        // The first device edits while offline; the attempt is dated.
        budget.name = "Offline geändert"
        first.clock = Date(timeIntervalSince1970: 1_800_000_100)
        server.offline = true
        await #expect(throws: FakeSyncServer.Offline.self) { try await first.sync() }
        server.offline = false

        // Later, the second device changes the same row and uploads it.
        let other = try #require(second.all(Budget.self).first)
        other.name = "Neuer auf dem anderen Gerät"
        server.time = Date(timeIntervalSince1970: 1_800_000_500)
        try await second.sync()

        first.clock = Date(timeIntervalSince1970: 1_800_000_900)
        let report = try await first.sync()

        #expect(report.supersededLocally == 1)
        #expect(server.tables[.budgets]?[key]?.string("name") == "Neuer auf dem anderen Gerät")
        #expect(try first.all(Budget.self).first?.name == "Neuer auf dem anderen Gerät")
    }

    @Test func aNewerOfflineChangeStillWins() async throws {
        let (server, first, second) = try await syncedPair()
        let budget = try #require(first.all(Budget.self).first)
        let key = SyncFormat.key(budget.id)

        let other = try #require(second.all(Budget.self).first)
        other.name = "Früher auf dem anderen Gerät"
        server.time = Date(timeIntervalSince1970: 1_800_000_100)
        try await second.sync()

        // The first device changed it afterwards, though it uploads only now.
        budget.name = "Später offline"
        first.clock = Date(timeIntervalSince1970: 1_800_000_300)
        server.offline = true
        await #expect(throws: FakeSyncServer.Offline.self) { try await first.sync() }
        server.offline = false

        first.clock = Date(timeIntervalSince1970: 1_800_000_900)
        let report = try await first.sync()

        #expect(report.supersededLocally == 0)
        #expect(server.tables[.budgets]?[key]?.string("name") == "Später offline")
        try await second.sync()
        #expect(try second.all(Budget.self).first?.name == "Später offline")
    }

    @Test func aChangeNobodyElseTouchedIsUploadedDespiteAWrongClock() async throws {
        let (server, first, _) = try await syncedPair()
        let budget = try #require(first.all(Budget.self).first)

        // The device clock is far behind the server's.
        budget.name = "Neu"
        first.clock = Date(timeIntervalSince1970: 1_000_000_000)
        let report = try await first.sync()

        #expect(report.supersededLocally == 0)
        #expect(server.tables[.budgets]?[SyncFormat.key(budget.id)]?.string("name") == "Neu")
    }

    @Test func archivingAndSortingAnAreaStaysOnTheDevice() async throws {
        let (server, first, second) = try await syncedPair()
        let group = try #require(first.all(BudgetGroup.self).first)
        let key = SyncFormat.key(group.id)

        group.isArchived = true
        group.sortOrder = 7
        group.name = "Umbenannt"
        try await first.sync()
        try await second.sync()

        let theirs = try #require(second.all(BudgetGroup.self).first)
        // Shared things still travel, the personal choices do not.
        #expect(theirs.name == "Umbenannt")
        #expect(!theirs.isArchived)
        #expect(theirs.sortOrder != 7)
        #expect(server.tables[.households]?[key]?["is_archived"] != .bool(true))
        #expect(server.tables[.households]?[key]?["sort_order"] != .int(7))

        // And the other way round: archiving there leaves this device alone.
        theirs.isArchived = true
        try await second.sync()
        try await first.sync()
        #expect(try first.all(BudgetGroup.self).first?.isArchived == true)
        #expect(try first.all(BudgetGroup.self).first?.sortOrder == 7)
    }
}
#endif
