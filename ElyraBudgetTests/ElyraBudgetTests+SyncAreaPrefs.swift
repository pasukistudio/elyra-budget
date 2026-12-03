import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
@MainActor
extension ElyraBudgetTests {
    private func areaPair() async throws -> (FakeSyncServer, FakeDevice, FakeDevice) {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let second = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()
        try await second.sync()
        return (server, first, second)
    }

    private func area(_ device: FakeDevice) throws -> BudgetGroup {
        try #require(device.all(BudgetGroup.self).first)
    }

    @Test func archivingAndSortingAnAreaFollowsThePersonToTheirOtherDevices() async throws {
        let (server, first, second) = try await areaPair()
        let key = SyncFormat.key(try area(first).id)
        // A new device with standard values uploads nothing.
        #expect(server.areaPrefUploads == 0)

        let mine = try area(first)
        mine.isArchived = true
        mine.sortOrder = 7
        mine.name = "Umbenannt"
        try await first.sync()
        try await second.sync()

        let theirs = try area(second)
        #expect(theirs.name == "Umbenannt")
        #expect(theirs.isArchived)
        #expect(theirs.sortOrder == 7)
        // The area itself does not carry the choice.
        #expect(server.tables[.households]?[key]?["is_archived"] == nil)
        #expect(server.tables[.households]?[key]?["sort_order"] == nil)
        #expect(server.areaPrefRows["a"]?[key]?["sort_order"] == .int(7))

        // The way back, and nothing is sent twice.
        theirs.isArchived = false
        try await second.sync()
        try await first.sync()
        #expect(!(try area(first).isArchived))
        #expect(try area(first).sortOrder == 7)
        let uploads = server.areaPrefUploads
        try await first.sync()
        try await second.sync()
        #expect(server.areaPrefUploads == uploads)
    }

    @Test func eachMemberKeepsTheirOwnChoiceOfASharedArea() async throws {
        let (server, first, _) = try await areaPair()
        let key = SyncFormat.key(try area(first).id)
        let partner = try FakeDevice(server: server)

        server.account = "b"
        try await partner.sync()
        #expect(!(try area(partner).isArchived))

        // The second member archives and moves the area.
        try area(partner).isArchived = true
        try area(partner).sortOrder = 4
        try await partner.sync()
        #expect(server.areaPrefRows["b"]?[key]?["is_archived"] == .bool(true))

        // The first member's choice is untouched, in both directions.
        server.account = "a"
        try await first.sync()
        #expect(!(try area(first).isArchived))
        #expect(server.areaPrefRows["a"]?[key] == nil)

        try area(first).sortOrder = 2
        try await first.sync()
        server.account = "b"
        try await partner.sync()
        #expect(try area(partner).sortOrder == 4 && area(partner).isArchived)
    }

    @Test func aDatabaseWithoutTheTableLeavesTheChoiceOnTheDevice() async throws {
        let (server, first, second) = try await areaPair()
        server.supportsAreaPrefs = false

        try area(first).isArchived = true
        try area(first).sortOrder = 5
        let report = try await first.sync()
        // No error for the person, and nothing changes on the device.
        #expect(report.problems.isEmpty)
        #expect(try area(first).isArchived && area(first).sortOrder == 5)
        #expect(server.areaPrefUploads == 0)

        // Not asked again at once.
        let requests = server.areaPrefRequests
        try await first.sync()
        #expect(server.areaPrefRequests == requests)

        // Once the server has the table and the pause is over, the choice goes up.
        server.supportsAreaPrefs = true
        first.clock = server.time.addingTimeInterval(2 * 3_600)
        try await first.sync()
        #expect(server.areaPrefUploads == 1)
        try await second.sync()
        #expect(try area(second).isArchived && area(second).sortOrder == 5)
    }

    @Test func aChangeMadeHereWinsOverTheAccountsOlderValue() async throws {
        let (server, first, second) = try await areaPair()
        let key = SyncFormat.key(try area(first).id)
        try area(first).sortOrder = 3
        try await first.sync()
        try await second.sync()
        #expect(try area(second).sortOrder == 3)

        // Both change before either syncs: the one that syncs later is the one
        // the account keeps, and the other device follows.
        try area(first).sortOrder = 8
        try area(second).sortOrder = 9
        try await first.sync()
        try await second.sync()
        try await first.sync()
        #expect(server.areaPrefRows["a"]?[key]?["sort_order"] == .int(9))
        #expect(try area(first).sortOrder == 9 && area(second).sortOrder == 9)
    }
}
#endif
