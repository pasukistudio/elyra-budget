import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// What used to be repaired before the first upload (`TransferRepair`): an
/// entry without an area, the same ID twice, an amount with three decimal
/// places. Signing in now uploads the local data without that step.
@MainActor
extension ElyraBudgetTests {
    private func deviceWithOldBaggage() throws -> FakeDevice {
        let server = FakeSyncServer()
        server.roundsAmounts = true
        let device = try FakeDevice(server: server)
        let group = BudgetGroup(name: "Haushalt")
        device.context.insert(group)
        device.context.insert(Transaction(title: "ok", amount: 10, group: group))
        device.context.insert(Transaction(title: "genau", amount: Decimal(string: "1.005")!, group: group))
        let first = Transaction(title: "doppelt", amount: 5, group: group)
        let second = Transaction(title: "doppelt", amount: 5, group: group)
        second.id = first.id
        device.context.insert(first)
        device.context.insert(second)
        // Without an area.
        device.context.insert(Transaction(title: "ohne Bereich", amount: 2))
        try device.context.save()
        return device
    }

    @Test func signingInWithOldBaggageUploadsWithoutProblems() async throws {
        let device = try deviceWithOldBaggage()
        // As the coordinator does before every sync.
        try DuplicateRecordCleaner.run(in: device.context)

        let report = try await device.sync()

        #expect(report.problems.isEmpty, "\(report.problems)")
        let titles = (device.server.tables[.transactions] ?? [:]).values.compactMap { $0.string("title") }.sorted()
        #expect(titles == ["doppelt", "genau", "ok"], "\(titles)")
    }

    @Test func aSecondSyncAfterOldBaggageChangesNothing() async throws {
        let device = try deviceWithOldBaggage()
        try DuplicateRecordCleaner.run(in: device.context)
        try await device.sync()
        let uploadsAfterFirst = device.server.uploads
        let amountsAfterFirst = try device.all(Transaction.self).map(\.amount).sorted()

        let report = try await device.sync()

        #expect(report.problems.isEmpty, "\(report.problems)")
        #expect(report.uploaded == 0, "uploaded \(report.uploaded)")
        #expect(device.server.uploads == uploadsAfterFirst, "server writes changed")
        #expect(try device.all(Transaction.self).map(\.amount).sorted() == amountsAfterFirst)
    }

    @Test func aNewDeviceGetsTheSameAfterOldBaggage() async throws {
        let device = try deviceWithOldBaggage()
        try DuplicateRecordCleaner.run(in: device.context)
        try await device.sync()

        let other = try FakeDevice(server: device.server)
        let report = try await other.sync()

        #expect(report.problems.isEmpty, "\(report.problems)")
        let amounts = try other.all(Transaction.self).map(\.amount).sorted()
        #expect(amounts == [Decimal(string: "1.01")!, 5, 10], "\(amounts)")
    }
}
