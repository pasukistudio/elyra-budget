import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
@MainActor
extension ElyraBudgetTests {
    /// A member can point a row at the file of another booking in the same
    /// area. That path must not be noted as this booking's receipt, or a later
    /// deletion here would remove the other booking's file from the server.
    @Test func aForeignReceiptPathIsNeverNotedOrDeleted() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()
        let item = try #require(first.all(Transaction.self).first)
        let household = try #require(item.group?.id)
        // Same area, but the folder of another booking.
        let foreign = SyncReceipt.path(household: household, transaction: UUID(), filename: "fremd.jpg")
        server.files[foreign] = Data([0xFF, 0xD8, 9])
        var row = try #require(server.tables[.transactions]?[SyncFormat.key(item.id)])
        row[SyncReceipt.column] = .string(foreign)
        try await server.upsert([row], into: .transactions)

        let second = try FakeDevice(server: server)
        try await second.sync()
        let copy = try #require(second.all(Transaction.self).first)
        #expect(copy.receiptData == nil)

        second.context.delete(copy)
        try second.context.save()
        try await second.sync()

        #expect(server.files[foreign] != nil)
    }
}
#endif
