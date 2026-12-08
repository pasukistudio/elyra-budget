import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Back in the first account, before the first sync got through: what is
/// changed or deleted then must not be lost (#359).
@MainActor
extension ElyraBudgetTests {
    private struct Returned {
        var device: FakeDevice
        var server: FakeSyncServer
        var area: UUID
    }

    /// A → B → A with an area that has a second member. "Weg" is a second
    /// booking, `inCopy` runs while signed in with B.
    private func returned(inCopy: (ModelContext) throws -> Void = { _ in }) async throws -> Returned {
        let origins = CopyOrigins(url: URL.temporaryDirectory.appending(path: "copies-\(UUID().uuidString).json"))
        let server = FakeSyncServer()
        server.separateAccounts = true
        server.account = "a"
        let device = try FakeDevice(server: server)
        device.origins = origins
        try device.fill()
        let group = try #require(device.all(BudgetGroup.self).first)
        device.context.insert(Transaction(title: "Weg", amount: 3, group: group))
        let shopping = try #require(device.all(Transaction.self).first { $0.title == "Einkauf" })
        shopping.receiptFilename = "ABC-Bon.jpg"
        shopping.receiptData = Data([0xFF, 0xD8, 9])
        try await device.sync()
        let area = group.id
        server.members[SyncFormat.key(area)]?.insert("c")
        let stateA = device.state

        server.account = "b"
        device.state = SyncState()
        try AccountTakeover.keepData(
            device.context, user: UUID(), foreign: [area], knownAreas: [],
            defaults: UserDefaults(suiteName: "NachDemWechsel-\(UUID().uuidString)")!, origins: origins
        ) {}
        try await device.sync()
        let stateB = device.state
        try inCopy(device.context)
        try device.context.save()

        server.account = "a"
        var memory = stateA
        try AccountTakeover.keepData(
            device.context, user: UUID(),
            foreign: Set(stateB.households.keys.compactMap(UUID.init(uuidString:))),
            knownAreas: [area], shared: [area], memory: stateA, saveMemory: { memory = $0 },
            defaults: UserDefaults(suiteName: "NachDemWechsel-\(UUID().uuidString)")!, origins: origins
        ) {}
        device.state = memory
        return Returned(device: device, server: server, area: area)
    }

    private func failOneSync(_ returned: Returned) async throws {
        returned.server.offline = true
        await #expect(throws: FakeSyncServer.Offline.self) { try await returned.device.sync() }
        returned.server.offline = false
    }

    private func live(_ server: FakeSyncServer, _ table: SyncTable, column: String) -> [String] {
        (server.tables[table] ?? [:]).values
            .filter { !$0.isDeleted && server.members[$0.string("household_id") ?? ""]?.contains("a") == true }
            .compactMap { $0.string(column) }
            .sorted()
    }

    private func booking(_ title: String, _ device: FakeDevice) throws -> Transaction {
        try #require(device.all(Transaction.self).first { $0.title == title })
    }

    @Test func changesAndDeletionsBeforeTheFirstSyncAfterComingBackAreKept() async throws {
        let returned = try await returned()
        let device = returned.device
        try await failOneSync(returned)
        try booking("Einkauf", device).title = "Wocheneinkauf"
        device.context.delete(try booking("Weg", device))
        let group = try #require(device.all(BudgetGroup.self).first)
        device.context.insert(Transaction(title: "Neu", amount: 5, group: group))

        let report = try await device.sync()

        #expect(report.problems.isEmpty)
        #expect(live(returned.server, .transactions, column: "title") == ["Neu", "Wocheneinkauf"])
        #expect(try device.all(Transaction.self).map(\.title).sorted() == ["Neu", "Wocheneinkauf"])
        let again = try await device.sync()
        #expect(again.problems.isEmpty)
        #expect(try device.all(Transaction.self).count == 2)
    }

    @Test func whatWasChangedInTheCopyStillGivesWayInASharedArea() async throws {
        let returned = try await returned { context in
            let items = try context.fetch(FetchDescriptor<Transaction>())
            items.first { $0.title == "Einkauf" }?.title = "In B geändert"
            items.filter { $0.title == "Weg" }.forEach(context.delete)
        }
        try await failOneSync(returned)

        let report = try await returned.device.sync()

        #expect(report.problems.isEmpty)
        #expect(report.deletedRemotely == 0)
        #expect(live(returned.server, .transactions, column: "title") == ["Einkauf", "Weg"])
        #expect(try returned.device.all(Transaction.self).map(\.title).sorted() == ["Einkauf", "Weg"])
    }

    @Test func aChangeSomeoneElseMadeMeanwhileWinsAndIsReported() async throws {
        let returned = try await returned()
        let device = returned.device
        try await failOneSync(returned)
        returned.server.account = "c"
        let other = try FakeDevice(server: returned.server)
        try await other.sync()
        try booking("Einkauf", other).title = "Vom Mitglied"
        try await other.sync()
        returned.server.account = "a"
        try booking("Einkauf", device).title = "Von mir"

        let report = try await device.sync()

        #expect(report.supersededLocally == 1)
        #expect(live(returned.server, .transactions, column: "title") == ["Vom Mitglied", "Weg"])
        #expect(try device.all(Transaction.self).map(\.title).sorted() == ["Vom Mitglied", "Weg"])
    }

    @Test func aChangeIsKeptWhenTheFirstSyncStopsHalfway() async throws {
        let returned = try await returned()
        let device = returned.device
        try booking("Einkauf", device).title = "Wocheneinkauf"
        returned.server.failUploadsOf = .transactions
        let first = try await device.sync()
        #expect(!first.problems.isEmpty)
        returned.server.failUploadsOf = nil
        returned.server.failDownloads = true
        try await device.sync()
        returned.server.failDownloads = false

        let report = try await device.sync()

        #expect(report.problems.isEmpty)
        #expect(live(returned.server, .transactions, column: "title") == ["Weg", "Wocheneinkauf"])
    }

    @Test func aChangeNextToAReceiptKeepsTheReceipt() async throws {
        let returned = try await returned()
        let device = returned.device
        try await failOneSync(returned)
        try booking("Einkauf", device).title = "Wocheneinkauf"

        try await device.sync()

        let row = try #require((returned.server.tables[.transactions] ?? [:]).values.first {
            $0.string("title") == "Wocheneinkauf"
        })
        #expect(row.string(SyncReceipt.column) != nil)
        #expect(try booking("Wocheneinkauf", device).receiptFilename == "ABC-Bon.jpg")
    }

    /// The other way an area takes the account's rows first: it went through the
    /// other account's own "Persönlich".
    @Test func changesAreKeptAfterComingBackThroughAnotherPersonalArea() async throws {
        let w = try Wechsel()
        w.server.account = "b"
        let other = try FakeDevice(server: w.server)
        let theirs = BudgetGroup(name: "Persönlich")
        other.context.insert(theirs)
        other.context.insert(Transaction(title: "Kino", amount: 8, group: theirs))
        try await other.sync()
        let mine = BudgetGroup(name: "Persönlich")
        w.phone.context.insert(mine)
        w.phone.context.insert(Transaction(title: "Brot", amount: 5, group: mine))
        w.phone.context.insert(Transaction(title: "Weg", amount: 3, group: mine))
        try await w.sync()
        try await w.take(into: "b")
        try await w.take(into: "a", thenSync: false)

        try booking("Brot", w.phone).title = "Brötchen"
        w.phone.context.delete(try booking("Weg", w.phone))
        try w.phone.context.save()
        try await w.sync()

        #expect(try await w.live("a", .transactions) == ["Brötchen", "Kino"])
        #expect(try w.phone.all(Transaction.self).map(\.title).sorted() == ["Brötchen", "Kino"])
    }

    /// The download went through, the upload did not; then a member changes the
    /// same booking. The older change from here must not replace theirs.
    @Test func aLaterChangeOfAMemberWinsAfterAHalfwayFirstSync() async throws {
        let returned = try await returned()
        let device = returned.device
        let server = returned.server
        try booking("Einkauf", device).title = "Von mir"
        server.failUploadsOf = .transactions
        device.clockOverride = server.time.addingTimeInterval(-1)
        let first = try await device.sync()
        #expect(!first.problems.isEmpty)
        server.failUploadsOf = nil

        server.account = "c"
        let other = try FakeDevice(server: server)
        try await other.sync()
        try booking("Einkauf", other).title = "Vom Mitglied"
        try await other.sync()
        server.account = "a"
        device.clockOverride = server.time.addingTimeInterval(60)

        let report = try await device.sync()

        #expect(report.supersededLocally == 1)
        #expect(live(server, .transactions, column: "title") == ["Vom Mitglied", "Weg"])
        #expect(try device.all(Transaction.self).map(\.title).sorted() == ["Vom Mitglied", "Weg"])
    }
}
