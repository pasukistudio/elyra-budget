import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// A → empty B with "Gerät zurücksetzen" → A: A's areas come back.
@MainActor
extension ElyraBudgetTests {
    /// `withPersonal`: the app gives the emptied device a "Persönlich", which
    /// goes up into B.
    @Test(arguments: [false, true])
    func comingBackAfterResettingForAnEmptyAccountFetchesTheAreasAgain(withPersonal: Bool) async throws {
        let server = FakeSyncServer()
        server.separateAccounts = true
        server.account = "a"
        let userA = UUID(), userB = UUID()
        let device = try FakeDevice(server: server)
        try device.fill()
        try await device.sync()
        let storeA = SyncStateStore(user: userA)
        try storeA.save(device.state)
        defer { storeA.remove() }

        // The empty account B, "Gerät zurücksetzen".
        server.account = "b"
        let folder = URL.temporaryDirectory.appending(path: "Sicherungen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: "LeeresKonto-\(UUID().uuidString)"))
        try AccountTakeover.resetDevice(device.context, backupDirectory: folder, user: userB, defaults: defaults)
        device.state = SyncState()
        if withPersonal { device.context.insert(BudgetGroup.personal()) }
        try await device.sync()
        let tablesOfB = server.tables

        server.account = "a"
        device.state = storeA.load()
        let report = try await device.sync()

        #expect(try device.all(Transaction.self).map(\.title) == ["Einkauf"])
        #expect(try device.all(BudgetGroup.self).map(\.name).contains("Haushalt"))
        #expect(report.deletedRemotely == 0)
        for (table, rows) in tablesOfB {
            for (id, row) in rows { #expect(server.tables[table]?[id] == row) }
        }
        // B's "Persönlich" stays on the device and is refused by A; that was so before.
        #expect(report.problems.isEmpty != withPersonal)
        // Settled: the next sync sends nothing.
        let uploads = server.uploads
        try await device.sync()
        #expect(server.uploads == uploads)
    }
}
