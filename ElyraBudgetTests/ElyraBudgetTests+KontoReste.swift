import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func aNewDeviceJoinsTheAccountsPersonalAreaEvenWithSpacesInTheName() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let remote = BudgetGroup(name: "Persönlich ")
        first.context.insert(remote)
        first.context.insert(Transaction(title: "Alt", amount: 5, group: remote))
        try await first.sync()

        let second = try FakeDevice(server: server)
        let local = BudgetGroup(name: "Persönlich")
        second.context.insert(local)
        second.context.insert(Transaction(title: "Neu", amount: 7, group: local))
        try await second.sync()

        let groups = try second.all(BudgetGroup.self)
        #expect(groups.count == 1)
        #expect(Set(try second.all(Transaction.self).map(\.title)) == ["Alt", "Neu"])
    }

    /// Another person's shared area called "Personal" is never taken for the
    /// own personal area.
    @Test func aSharedAreaCalledPersonalIsNotAdopted() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let shared = BudgetGroup(name: "Personal")
        first.context.insert(shared)
        try await first.sync()
        server.peopleInArea[SyncFormat.key(shared.id)] = 2

        let second = try FakeDevice(server: server)
        let local = BudgetGroup(name: "Persönlich")
        let localID = local.id
        second.context.insert(local)
        try await second.sync()

        let groups = try second.all(BudgetGroup.self)
        #expect(groups.count == 2)
        #expect(groups.contains { $0.id == localID && $0.name == "Persönlich" })
    }

    @Test func personalCountsByNameOnlyWithoutPersonlich() {
        let real = BudgetGroup(name: "Persönlich")
        let older = BudgetGroup(name: "Personal")
        #expect(real.isPersonal(among: [real, older]))
        #expect(!older.isPersonal(among: [real, older]))
        #expect(AccountService.canInvite(to: older, among: [real, older]))
        // An English device has only "Personal".
        #expect(older.isPersonal(among: [older]))
        // The real one stays permanent, the older one can go.
        #expect(BudgetGroup.isPermanent(real, among: [real, older]))
        #expect(!BudgetGroup.isPermanent(older, among: [real, older]))
        // Saving the older area again with its name is no clash.
        #expect(!BudgetGroup.isNameTaken("Personal", for: older, among: [real, older]))
        #expect(BudgetGroup.isNameTaken("Personal", for: nil, among: [real, older]))
    }

    @Test func oldBackupsBeforeAResetOrSwitchAreCleanedUp() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "backups-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        func make(_ name: String) throws {
            try Data("x".utf8).write(to: directory.appending(path: name))
        }
        for day in 1...8 {
            try make("ElyraBudget-vor-Zuruecksetzen-2026120\(day)T100000.json")
        }
        // Made before the resets: the backup of the switch stays all the same.
        try make("ElyraBudget-vor-Umstellung-20261101T100000.json")
        try make("Mein-Export.json")

        AccountTakeover.pruneBackups(in: directory, keeping: 5)

        let left = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        #expect(left.count == 7)
        #expect(left.contains("Mein-Export.json"))
        #expect(left.contains("ElyraBudget-vor-Umstellung-20261101T100000.json"))
        // The newest five resets stay: days 4 to 8.
        #expect(left.contains("ElyraBudget-vor-Zuruecksetzen-20261204T100000.json"))
        #expect(!left.contains("ElyraBudget-vor-Zuruecksetzen-20261203T100000.json"))
    }
}
