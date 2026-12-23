import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// A backup brings back what was deleted since, also in the account.
@MainActor
extension ElyraBudgetTests {
    /// One booking, synced, backed up, deleted and the deletion synced.
    private func deletedAfterBackup() async throws -> (FakeSyncServer, FakeDevice, Data, UUID) {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        try await device.sync()
        let data = try ElyraBudgetBackupService.exportData(from: device.context)
        let item = try #require(device.all(Transaction.self).first)
        let id = item.id
        device.context.delete(item)
        try await device.sync()
        #expect(server.tables[.transactions]?[SyncFormat.key(id)]?.isDeleted == true)
        return (server, device, data, id)
    }

    private func restore(_ data: Data, on device: FakeDevice) throws {
        let areas = try SyncEngine.areaKeys(in: device.context)
        try ElyraBudgetBackupService.importData(data, into: device.context)
        device.state.noteImport(try SyncEngine.rowKeys(in: device.context), replacing: areas, at: device.clock)
    }

    @Test func anImportBringsBackWhatWasDeletedSince() async throws {
        let (server, device, data, id) = try await deletedAfterBackup()
        try restore(data, on: device)
        let report = try await device.sync()

        #expect(report.problems.isEmpty)
        #expect(try device.all(Transaction.self).map(\.id) == [id])
        #expect(server.tables[.transactions]?[SyncFormat.key(id)]?.isDeleted == false)
        // Nothing left to do, and another device gets it once.
        let uploads = server.uploads
        try await device.sync()
        #expect(server.uploads == uploads)
        let second = try FakeDevice(server: server)
        try await second.sync()
        #expect(try second.all(Transaction.self).map(\.id) == [id])
    }

    /// The deletion was made elsewhere and has not arrived here yet.
    @Test func anImportAlsoWinsOverADeletionNotYetDownloaded() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        try await device.sync()
        let other = try FakeDevice(server: server)
        try await other.sync()
        let data = try ElyraBudgetBackupService.exportData(from: device.context)
        other.context.delete(try #require(other.all(Transaction.self).first))
        try await other.sync()

        try restore(data, on: device)
        try await device.sync()
        #expect(try device.all(Transaction.self).count == 1)
        try await other.sync()
        #expect(try other.all(Transaction.self).count == 1)
    }

    /// A deletion made after the import is newer and stays.
    @Test func aDeletionAfterTheImportStays() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        try await device.sync()
        let other = try FakeDevice(server: server)
        try await other.sync()
        let data = try ElyraBudgetBackupService.exportData(from: device.context)
        try restore(data, on: device)

        server.time = server.time.addingTimeInterval(3_600)
        other.context.delete(try #require(other.all(Transaction.self).first))
        try await other.sync()
        try await device.sync()
        #expect(try device.all(Transaction.self).isEmpty)
        #expect(server.tables[.transactions]?.values.allSatisfy(\.isDeleted) == true)
    }

    /// "Aus dem Konto zurückholen" for held deletions ends the import's note:
    /// otherwise a later upload could bring back an entry next to the one that
    /// replaced it.
    @Test func restoringFromTheAccountForgetsTheImport() async throws {
        let (server, device, data, id) = try await deletedAfterBackup()
        try restore(data, on: device)
        let group = try #require(device.all(BudgetGroup.self).first)
        try device.engine.restoreMissing(in: group.id)
        let known = device.state.households[SyncFormat.key(group.id)]
        #expect(known?.imported == nil && known?.importedAt == nil)
        try await device.sync()
        #expect(server.tables[.transactions]?[SyncFormat.key(id)]?.isDeleted == true)
        #expect(try device.all(Transaction.self).isEmpty)
    }

    /// A backup is a backup: also what another member of a shared area deleted
    /// is there again for everyone.
    @Test func anImportBringsBackWhatAnotherMemberDeleted() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        try await device.sync()
        let other = try FakeDevice(server: server)
        try await other.sync()
        let group = try #require(device.all(BudgetGroup.self).first)
        server.members[SyncFormat.key(group.id)] = ["a", "b"]
        let data = try ElyraBudgetBackupService.exportData(from: device.context)

        server.account = "b"
        other.context.delete(try #require(other.all(Transaction.self).first))
        try await other.sync()
        server.account = "a"
        try await device.sync()
        #expect(try device.all(Transaction.self).isEmpty)

        try restore(data, on: device)
        let report = try await device.sync()
        #expect(report.problems.isEmpty)
        #expect(try device.all(Transaction.self).map(\.title) == ["Einkauf"])
        server.account = "b"
        try await other.sync()
        #expect(try other.all(Transaction.self).map(\.title) == ["Einkauf"])
    }

    /// An area made after the backup is gone here after the import, but not by
    /// choice: it comes back from the account.
    @Test func anAreaMissingInTheBackupComesBackFromTheAccount() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        try await device.sync()
        let data = try ElyraBudgetBackupService.exportData(from: device.context)
        let newer = BudgetGroup(name: "Verein")
        device.context.insert(newer)
        device.context.insert(Transaction(title: "Beitrag", amount: 20, group: newer))
        try await device.sync()

        try restore(data, on: device)
        #expect(try device.all(BudgetGroup.self).map(\.name) == ["Haushalt"])
        let report = try await device.sync()
        #expect(report.problems.isEmpty)
        #expect(try Set(device.all(BudgetGroup.self).map(\.name)) == ["Haushalt", "Verein"])
        #expect(try Set(device.all(Transaction.self).map(\.title)) == ["Einkauf", "Beitrag"])
        #expect(server.tables[.transactions]?.values.contains(where: \.isDeleted) == false)
    }

    /// An area the person took off this device before the import stays off.
    @Test func anAreaRemovedBeforeTheImportStaysAway() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        try await device.sync()
        let data = try ElyraBudgetBackupService.exportData(from: device.context)
        let newer = BudgetGroup(name: "Verein")
        device.context.insert(newer)
        try await device.sync()
        device.context.delete(newer)
        try await device.sync()

        try restore(data, on: device)
        try await device.sync()
        #expect(try device.all(BudgetGroup.self).map(\.name) == ["Haushalt"])
    }
}
