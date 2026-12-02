import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
@MainActor
extension ElyraBudgetTests {
    private func withReceipt() async throws -> (FakeSyncServer, FakeDevice, FakeDevice) {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let second = try FakeDevice(server: server)
        try first.fill()
        let item = try #require(first.all(Transaction.self).first)
        item.receiptFilename = "ABC-Quittung März.jpg"
        item.receiptData = Data([0xFF, 0xD8, 1, 2, 3])
        try await first.sync()
        try await second.sync()
        return (server, first, second)
    }

    @Test func receiptReachesASecondDeviceOnce() async throws {
        let (server, first, second) = try await withReceipt()

        let copy = try #require(second.all(Transaction.self).first)
        #expect(copy.receiptFilename == "ABC-Quittung März.jpg")
        #expect(copy.receiptData == Data([0xFF, 0xD8, 1, 2, 3]))

        let rows = server.uploads
        try await first.sync()
        try await second.sync()
        #expect(server.uploads == rows)
        #expect(server.fileUploads == 1)
    }

    @Test func movedBookingArrivesWithItsReceiptOnASecondDevice() async throws {
        let (server, first, second) = try await withReceipt()
        let target = BudgetGroup(name: "Belegtest")
        first.context.insert(target)
        let item = try #require(first.all(Transaction.self).first)
        try SwiftDataTransactionRepository(modelContext: first.context).update(
            item,
            with: TransactionDraft(
                title: item.title, amount: item.amount, date: item.date, note: item.note,
                type: item.type, budget: nil, group: target,
                receiptFilename: item.receiptFilename, receiptData: item.receiptData
            ),
            roundUp: RoundUpContext(savingsGoals: [], contributions: [])
        )

        try await first.sync()
        try await second.sync()
        try await first.sync()
        try await second.sync()

        for device in [first, second] {
            let all = try device.all(Transaction.self)
            #expect(all.count == 1)
            #expect(all.first?.group?.name == "Belegtest")
            #expect(all.first?.receiptData == Data([0xFF, 0xD8, 1, 2, 3]))
        }
        #expect(server.files.count == 1)
    }

    @Test func removedAndReplacedReceiptsFollow() async throws {
        let (server, first, second) = try await withReceipt()

        let copy = try #require(second.all(Transaction.self).first)
        copy.receiptFilename = "DEF-neu.pdf"
        copy.receiptData = Data([0x25, 0x50, 0x44, 0x46])
        try await second.sync()
        try await first.sync()
        let original = try #require(first.all(Transaction.self).first)
        #expect(original.receiptFilename == "DEF-neu.pdf")
        #expect(original.receiptData == Data([0x25, 0x50, 0x44, 0x46]))
        #expect(server.files.count == 1)

        original.receiptFilename = nil
        original.receiptData = nil
        try await first.sync()
        try await second.sync()
        #expect(copy.receiptFilename == nil)
        #expect(copy.receiptData == nil)
        #expect(server.files.isEmpty)
    }

    @Test func deletedTransactionTakesItsReceiptAlong() async throws {
        let (server, first, _) = try await withReceipt()
        first.context.delete(try #require(first.all(Transaction.self).first))
        try await first.sync()
        #expect(server.files.isEmpty)
    }

    /// Before receipts were synced, one device had the file and one did not.
    @Test func deviceWithoutTheReceiptDoesNotRemoveIt() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let second = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()
        try await second.sync()

        let item = try #require(first.all(Transaction.self).first)
        item.receiptFilename = "beleg.jpg"
        item.receiptData = Data([0xFF, 0xD8, 9])
        try #require(second.all(Transaction.self).first).title = "ohne Beleg bearbeitet"
        try await first.sync()
        try await second.sync()
        try await first.sync()
        try await second.sync()

        #expect(server.files.count == 1)
        #expect(item.receiptData == Data([0xFF, 0xD8, 9]))
        #expect(try second.all(Transaction.self).first?.receiptData == Data([0xFF, 0xD8, 9]))
    }

    /// First contact: the account has the row, only this device the receipt.
    @Test func receiptOnlyOnThisDeviceIsUploadedOnFirstContact() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()

        let second = try FakeDevice(server: server)
        try await second.sync()
        let item = try #require(second.all(Transaction.self).first)
        item.receiptFilename = "beleg.jpg"
        item.receiptData = Data([0xFF, 0xD8, 7])
        second.state = SyncState()
        try await second.sync()
        try await first.sync()

        #expect(server.files.count == 1)
        #expect(try first.all(Transaction.self).first?.receiptData == Data([0xFF, 0xD8, 7]))
    }

    @Test func refusedReceiptDoesNotHoldBackTheBooking() async throws {
        let server = FakeSyncServer()
        server.refusesReceipts = true
        let first = try FakeDevice(server: server)
        try first.fill()
        let item = try #require(first.all(Transaction.self).first)
        item.receiptFilename = "beleg.jpg"
        item.receiptData = Data([0xFF, 0xD8, 4])

        let report = try await first.sync()
        let rows = server.uploads
        try await first.sync()

        #expect(report.skippedReceipts == 1)
        #expect(report.problems.isEmpty)
        #expect(server.tables[.transactions]?.count == 1)
        #expect(server.uploads == rows)
        #expect(item.receiptData != nil)
    }

    @Test func oversizedReceiptStaysLocalWithoutBlockingTheSync() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        try first.fill()
        let item = try #require(first.all(Transaction.self).first)
        item.receiptFilename = "gross.pdf"
        item.receiptData = Data(count: SyncReceipt.sizeLimit + 1)

        let report = try await first.sync()
        let rows = server.uploads
        try await first.sync()

        #expect(report.skippedReceipts == 1)
        #expect(report.problems.isEmpty)
        #expect(server.files.isEmpty)
        #expect(server.uploads == rows)
        #expect(item.receiptData != nil)
    }
}
#endif
