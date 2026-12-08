import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
struct ArchivdatumTests {
    private let calendar = Calendar.current

    private func monthsAgo(_ months: Int) -> Date {
        calendar.date(byAdding: .month, value: -months, to: .now)!
    }

    @Test func aLaterChangeNoLongerMovesTheArchiveDate() {
        let budget = Budget(name: "Urlaub", limit: 300)
        budget.isArchived = true
        budget.archivedAt = monthsAgo(3)
        budget.updatedAt = .now

        #expect(budget.countsTowardsLimit(in: monthsAgo(3)))
        #expect(!budget.countsTowardsLimit(in: monthsAgo(2)))
        #expect(!budget.countsTowardsLimit(in: .now))
    }

    @Test func archivingSetsTheDateAndRestoringClearsIt() throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        let budget = try #require(device.all(Budget.self).first)
        let repository = SwiftDataBudgetRepository(modelContext: device.context)

        try repository.archive(budget)
        #expect(budget.archivedAt != nil)
        try repository.restore(budget, sortOrder: 0)
        #expect(budget.archivedAt == nil)
    }

    private func archived(on device: FakeDevice, at date: Date) throws -> Budget {
        try device.fill()
        let budget = try #require(device.all(Budget.self).first)
        budget.isArchived = true
        budget.archivedAt = date
        try device.context.save()
        return budget
    }

    @Test func theDateArrivesOnAnotherDevice() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let date = monthsAgo(4)
        let budget = try archived(on: first, at: date)
        try await first.sync()

        let second = try FakeDevice(server: server)
        try await second.sync()
        let copy = try #require(second.all(Budget.self).first { $0.id == budget.id })
        let received = try #require(copy.archivedAt)
        #expect(abs(received.timeIntervalSince(date)) < 1)

        // Nothing goes back and forth.
        let uploads = server.uploads
        try await second.sync()
        try await first.sync()
        #expect(server.uploads == uploads)
    }

    /// A device that does not know the date sends none.
    @Test func aBudgetWithoutADateSendsNoColumn() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        let budget = try archived(on: device, at: .now)
        budget.archivedAt = nil
        try device.context.save()
        try await device.sync()

        let row = try #require(server.tables[.budgets]?[SyncFormat.key(budget.id)])
        #expect(row["archived_at"] == nil)
    }

    /// As after the update: the budgets were downloaded before the app knew
    /// the date.
    @Test func anAreaSyncedBeforeStillGetsTheDate() async throws {
        let server = FakeSyncServer()
        server.lacksArchiveDates = true
        let first = try FakeDevice(server: server)
        let budget = try archived(on: first, at: monthsAgo(4))
        budget.archivedAt = nil
        try first.context.save()
        try await first.sync()
        let second = try FakeDevice(server: server)
        try await second.sync()

        // The column appears and is filled without the counter moving on.
        server.lacksArchiveDates = false
        let key = SyncFormat.key(budget.id)
        server.tables[.budgets]?[key]?["archived_at"] = SyncFormat.timestamp(monthsAgo(4))
        try await second.sync()

        #expect(try second.all(Budget.self).first { $0.id == budget.id }?.archivedAt != nil)
    }

    @Test func theBackupKeepsTheDate() throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        let date = monthsAgo(4)
        let budget = try archived(on: device, at: date)
        let id = budget.id

        let data = try ElyraBudgetBackupService.exportData(from: device.context)
        let other = try FakeDevice(server: FakeSyncServer())
        try ElyraBudgetBackupService.importData(data, into: other.context)

        let restored = try #require(other.all(Budget.self).first { $0.id == id }?.archivedAt)
        #expect(abs(restored.timeIntervalSince(date)) < 1)
    }
}
