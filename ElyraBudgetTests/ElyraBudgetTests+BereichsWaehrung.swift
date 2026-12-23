import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// The currency of an area is not changed by signing in or restoring.
@MainActor
struct BereichsWaehrungKontoTests {
    private func currency(_ server: FakeSyncServer, _ id: UUID) -> String? {
        server.tables[.households]?[SyncFormat.key(id)]?.string("currency")
    }

    /// The account's "Persönlich" and a new device in another region (#544).
    @Test(arguments: [true, false])
    func firstSignInKeepsTheCurrencyOfAnAreaWithAmounts(withAmounts: Bool) async throws {
        let server = FakeSyncServer()
        let old = try FakeDevice(server: server)
        let account = BudgetGroup.personal()
        old.context.insert(account)
        if withAmounts {
            old.context.insert(Transaction(title: "Brot", amount: 3, group: account))
        }
        try await old.sync()

        let new = try FakeDevice(server: server)
        let local = BudgetGroup.personal(currency: .chf)
        new.context.insert(local)
        try await new.sync()
        try await new.sync()
        try await old.sync()

        let expected = withAmounts ? "EUR" : "CHF"
        #expect(local.id == account.id)
        #expect(local.currencyRawValue == expected)
        #expect(currency(server, account.id) == expected)
        #expect(account.currencyRawValue == expected)
    }

    /// A budget for one month only is an amount too.
    @Test func firstSignInKeepsTheCurrencyOfAnAreaWithOnlyAMonthlyBudget() async throws {
        let server = FakeSyncServer()
        let old = try FakeDevice(server: server)
        let account = BudgetGroup.personal()
        old.context.insert(account)
        let allocation = BudgetGroupMonthlyAllocation(monthStart: .now, amount: 500)
        old.context.insert(allocation)
        allocation.group = account
        try await old.sync()

        let new = try FakeDevice(server: server)
        let local = BudgetGroup.personal(currency: .chf)
        new.context.insert(local)
        try await new.sync()
        try await new.sync()

        #expect(local.id == account.id)
        #expect(local.currencyRawValue == "EUR")
        #expect(currency(server, account.id) == "EUR")
    }

    /// A backup from before an area was made takes it off the device; fetched
    /// again it keeps its currency, order and archive state (#546).
    @Test(arguments: [false, true])
    func anOlderBackupLeavesALaterAreaAlone(archived: Bool) async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        device.context.insert(BudgetGroup(name: "Haushalt"))
        try await device.sync()
        let data = try ElyraBudgetBackupService.exportData(from: device.context)
        let club = BudgetGroup(name: "Verein", currencyRawValue: "CHF")
        club.sortOrder = 3
        device.context.insert(club)
        device.context.insert(Transaction(title: "Beitrag", amount: 12, group: club))
        try await device.sync()
        club.isArchived = archived
        try await device.sync()
        try await device.sync()
        let id = club.id

        let areas = try SyncEngine.areaKeys(in: device.context)
        try ElyraBudgetBackupService.importData(data, into: device.context)
        device.state.noteImport(try SyncEngine.rowKeys(in: device.context), replacing: areas, at: device.clock)
        try await device.sync()
        try await device.sync()

        let fetched = try #require(device.all(BudgetGroup.self).first { $0.id == id })
        #expect(currency(server, id) == "CHF")
        #expect(fetched.currencyRawValue == "CHF")
        #expect(fetched.isArchived == archived)
        #expect(fetched.sortOrder == 3)
    }
}
