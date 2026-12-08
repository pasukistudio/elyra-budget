import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// A → B → A with "Daten übernehmen" where A's area has a second member: what
/// was done in the private copy must not change or delete shared data (#356).
@MainActor
extension ElyraBudgetTests {
    private struct Geteilt {
        let w: Wechsel
        /// The other member's phone.
        let d: FakeDevice
        let area: UUID
    }

    private func booking(_ title: String, on device: FakeDevice) throws -> Transaction {
        try #require(device.all(Transaction.self).first { $0.title == title })
    }

    private func add(_ title: String, on device: FakeDevice) throws {
        let group = try #require(device.all(BudgetGroup.self).first { $0.name == "WG" })
        device.context.insert(Transaction(title: title, amount: 3, budget: nil, group: group))
        try device.context.save()
    }

    private func syncD(_ g: Geteilt) async throws {
        g.w.server.account = "d"
        let report = try await g.d.sync()
        #expect(report.problems.isEmpty, "\(report.problems)")
    }

    private func geteilt() async throws -> Geteilt {
        let w = try Wechsel()
        let group = BudgetGroup(name: "WG")
        w.phone.context.insert(group)
        for title in ["Miete", "Strom", "Internet"] {
            w.phone.context.insert(Transaction(title: title, amount: 10, budget: nil, group: group))
        }
        try w.phone.context.save()
        try await w.sync()
        w.server.members[SyncFormat.key(group.id)] = ["a", "d"]
        let d = try FakeDevice(server: w.server)
        let result = Geteilt(w: w, d: d, area: group.id)
        try await syncD(result)
        try add("von D", on: d)
        try await syncD(result)
        try await w.sync()
        return result
    }

    private func amounts(_ g: Geteilt) async throws -> [String: Decimal] {
        g.w.server.account = "a"
        let rows = (g.w.server.tables[.transactions] ?? [:]).values.filter {
            $0.string("household_id") == SyncFormat.key(g.area) && $0.string("deleted_at") == nil
        }
        #expect(Set(rows.compactMap { $0.string("title") }).count == rows.count, "doppelt")
        return Dictionary(rows.map { ($0.string("title") ?? "", $0.decimal("amount") ?? 0) }) { first, _ in first }
    }

    @Test func changesAndDeletionsFromTheCopyDoNotReachASharedArea() async throws {
        let g = try await geteilt()
        try await g.w.take(into: "b")
        // In the private copy: delete, change, add.
        g.w.phone.context.delete(try booking("von D", on: g.w.phone))
        g.w.phone.context.delete(try booking("Internet", on: g.w.phone))
        try booking("Miete", on: g.w.phone).amount = 99
        try add("neu in der Kopie", on: g.w.phone)
        try await g.w.sync()
        // Meanwhile the other member changes and deletes.
        try await syncD(g)
        try booking("Strom", on: g.d).amount = 42
        try await syncD(g)

        try await g.w.take(into: "a")

        let expected: [String: Decimal] = ["Miete": 10, "Strom": 42, "Internet": 10, "von D": 3, "neu in der Kopie": 3]
        #expect(try await amounts(g) == expected)
        try await syncD(g)
        #expect(Set(try g.d.all(Transaction.self).map(\.title)) == Set(expected.keys))
        #expect(try g.w.phone.all(Transaction.self).count == expected.count)
        #expect(try booking("Miete", on: g.w.phone).amount == 10)
    }

    @Test func whatTheOtherMemberDeletedStaysDeleted() async throws {
        let g = try await geteilt()
        try await g.w.take(into: "b")
        try await syncD(g)
        g.d.context.delete(try booking("Strom", on: g.d))
        try await syncD(g)
        try await g.w.take(into: "a")
        #expect(try await amounts(g).keys.sorted() == ["Internet", "Miete", "von D"])
        #expect(try g.w.phone.all(Transaction.self).count == 3)
    }

    /// A booking moved out of the copy into a private area: the shared one stays.
    @Test func aBookingMovedOutOfTheCopyStaysInTheSharedArea() async throws {
        let g = try await geteilt()
        try await g.w.take(into: "b")
        let own = BudgetGroup(name: "Privat")
        g.w.phone.context.insert(own)
        // As the editor moves it.
        let item = try booking("von D", on: g.w.phone)
        try SwiftDataTransactionRepository(modelContext: g.w.phone.context).update(
            item,
            with: TransactionDraft(
                title: item.title, amount: item.amount, date: item.date, note: item.note,
                type: item.type, budget: nil, group: own, receiptFilename: nil, receiptData: nil
            ),
            roundUp: RoundUpContext(savingsGoals: [], contributions: [])
        )
        try await g.w.sync()
        try await g.w.take(into: "a")
        #expect(try await amounts(g).keys.sorted() == ["Internet", "Miete", "Strom", "von D"])
        #expect(try g.w.phone.all(Transaction.self).filter { $0.title == "von D" }.count == 2)
    }

    @Test func aReceiptAddedInTheCopyDoesNotReachTheSharedArea() async throws {
        let g = try await geteilt()
        try await g.w.take(into: "b")
        let item = try booking("von D", on: g.w.phone)
        item.receiptFilename = "ABC-Bon.jpg"
        item.receiptData = Data([0xFF, 0xD8, 9])
        try await g.w.sync()
        try await g.w.take(into: "a")
        try await g.w.sync()

        let row = try #require((g.w.server.tables[.transactions] ?? [:]).values.first {
            $0.string("household_id") == SyncFormat.key(g.area) && $0.string("title") == "von D"
        })
        #expect(row.string(SyncReceipt.column) == nil)
        try await syncD(g)
        #expect(try booking("von D", on: g.d).receiptData == nil)
    }
}
