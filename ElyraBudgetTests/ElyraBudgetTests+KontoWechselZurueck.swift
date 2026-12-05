import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
/// A → B → A on one device: after "Daten übernehmen" into B the areas on the
/// device carry B's IDs. Coming back to A must ask again and must not write
/// what is here into the wrong account.
@MainActor
extension ElyraBudgetTests {
    private func areaKeys(_ state: SyncState) -> Set<UUID> {
        Set(state.households.keys.compactMap(UUID.init(uuidString:)))
    }

    /// A syncs, B takes the data over, the device is back with A's memory.
    private func backWithA() async throws -> (device: FakeDevice, server: FakeSyncServer, stateA: SyncState, stateB: SyncState) {
        let server = FakeSyncServer()
        server.separateAccounts = true
        server.account = "a"
        let device = try FakeDevice(server: server)
        try device.fill()
        try await device.sync()
        let stateA = device.state

        server.account = "b"
        device.state = SyncState()
        let defaults = UserDefaults(suiteName: "KontoZurueck-\(UUID().uuidString)")!
        try AccountTakeover.keepData(device.context, user: UUID(), foreign: areaKeys(stateA), defaults: defaults) {}
        try await device.sync()
        let stateB = device.state

        server.account = "a"
        device.state = stateA
        return (device, server, stateA, stateB)
    }

    @Test func comingBackToTheFirstAccountAsksAgainBecauseTheAreasAreTheOtherOnes() async throws {
        let (device, _, stateA, stateB) = try await backWithA()
        let local = Set(try device.all(BudgetGroup.self).map(\.id))
        let foreign = AccountTakeover.foreignAreas(local: local, others: areaKeys(stateB), own: areaKeys(stateA))
        #expect(!foreign.isEmpty)
        #expect(AccountTakeover.isNeeded(
            switched: true, otherAccountSynced: true, hasSyncMemory: true,
            hasLocalData: true, hasForeignAreas: !foreign.isEmpty
        ))
        // The same account with only its own areas never asks.
        #expect(!AccountTakeover.isNeeded(
            switched: true, otherAccountSynced: true, hasSyncMemory: true,
            hasLocalData: true, hasForeignAreas: false
        ))
        #expect(AccountTakeover.foreignAreas(local: areaKeys(stateA), others: areaKeys(stateB), own: areaKeys(stateA)).isEmpty)
    }

    @Test func resettingAfterTheQuestionBringsTheFirstAccountsDataBack() async throws {
        let (device, server, stateA, _) = try await backWithA()
        let before = try device.all(Transaction.self).count
        try AccountTakeover.resetDevice(device.context)
        #expect(try device.all(BudgetGroup.self).isEmpty)
        // A's memory still lists its area, which is gone from here: pulled again.
        device.state = AccountTakeover.forgetting(stateA, missingFrom: Set(try device.all(BudgetGroup.self).map(\.id)))
        let report = try await device.sync()
        #expect(report.problems.isEmpty)
        #expect(try device.all(Transaction.self).count == before)
        #expect(try device.all(BudgetGroup.self).count == 1)
        _ = server
    }

    @Test func keepingTheDataAfterTheQuestionAddsTheCopyAndKeepsTheFirstAreaToo() async throws {
        let (device, server, stateA, stateB) = try await backWithA()
        let before = try device.all(Transaction.self).count
        let foreign = AccountTakeover.foreignAreas(
            local: Set(try device.all(BudgetGroup.self).map(\.id)),
            others: areaKeys(stateB), own: areaKeys(stateA)
        )
        let defaults = UserDefaults(suiteName: "KontoZurueck-\(UUID().uuidString)")!
        try AccountTakeover.keepData(device.context, user: UUID(), foreign: foreign, defaults: defaults) {}
        device.state = AccountTakeover.forgetting(stateA, missingFrom: Set(try device.all(BudgetGroup.self).map(\.id)))
        let report = try await device.sync()
        #expect(report.problems.isEmpty)
        // A's own area is back next to the copy of B's data, and nothing went to B.
        #expect(try device.all(BudgetGroup.self).count == 2)
        #expect(try device.all(Transaction.self).count == before * 2)
        #expect(server.members.values.filter { $0 == ["a"] }.count == 2)
    }

    @Test func forgettingOnlyDropsAreasThatAreNotOnTheDevice() {
        let here = UUID()
        let gone = UUID()
        var state = SyncState()
        state.households[SyncFormat.key(here)] = SyncState.Household()
        state.households[SyncFormat.key(gone)] = SyncState.Household()
        let result = AccountTakeover.forgetting(state, missingFrom: [here])
        #expect(Set(result.households.keys) == [SyncFormat.key(here)])
    }
}
#endif
