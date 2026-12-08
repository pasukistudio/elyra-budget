import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// A → B → A on one device: after "Daten übernehmen" into B the areas on the
/// device carry B's IDs. Coming back to A must ask again and must not write
/// what is here into the wrong account.
@MainActor
extension ElyraBudgetTests {
    private func areaKeys(_ state: SyncState) -> Set<UUID> {
        Set(state.households.keys.compactMap(UUID.init(uuidString:)))
    }

    private func scratchOrigins() -> CopyOrigins {
        CopyOrigins(url: URL.temporaryDirectory.appending(path: "copies-\(UUID().uuidString).json"))
    }

    /// A syncs, B takes the data over, the device is back with A's memory.
    private func backWithA(
        origins: CopyOrigins? = nil,
        userB: UUID = UUID()
    ) async throws -> (device: FakeDevice, server: FakeSyncServer, stateA: SyncState, stateB: SyncState) {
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
        try AccountTakeover.keepData(
            device.context, user: userB, foreign: areaKeys(stateA), knownAreas: [],
            defaults: defaults, origins: origins ?? scratchOrigins()
        ) {}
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

    @Test func keepingACopyWithoutARecordStillAddsItNextToTheFirstArea() async throws {
        // No record of where the copy came from (made before the record existed).
        let (device, server, stateA, stateB) = try await backWithA()
        let before = try device.all(Transaction.self).count
        let foreign = AccountTakeover.foreignAreas(
            local: Set(try device.all(BudgetGroup.self).map(\.id)),
            others: areaKeys(stateB), own: areaKeys(stateA)
        )
        let defaults = UserDefaults(suiteName: "KontoZurueck-\(UUID().uuidString)")!
        try AccountTakeover.keepData(
            device.context, user: UUID(), foreign: foreign, knownAreas: areaKeys(stateA), memory: stateA,
            defaults: defaults, origins: scratchOrigins()
        ) {}
        device.state = AccountTakeover.forgetting(stateA, missingFrom: Set(try device.all(BudgetGroup.self).map(\.id)))
        let report = try await device.sync()
        #expect(report.problems.isEmpty)
        // A's own area is back next to the copy of B's data, and nothing went to B.
        #expect(try device.all(BudgetGroup.self).count == 2)
        #expect(try device.all(Transaction.self).count == before * 2)
        #expect(server.members.values.filter { $0 == ["a"] }.count == 2)
    }

    private func keepBack(
        _ device: FakeDevice, user: UUID, own: SyncState, others: SyncState, origins: CopyOrigins
    ) throws {
        let foreign = AccountTakeover.foreignAreas(
            local: Set(try device.all(BudgetGroup.self).map(\.id)),
            others: areaKeys(others), own: areaKeys(own)
        )
        let defaults = UserDefaults(suiteName: "KontoZurueck-\(UUID().uuidString)")!
        try AccountTakeover.keepData(
            device.context, user: user, foreign: foreign, knownAreas: areaKeys(own), memory: own,
            defaults: defaults, origins: origins
        ) {}
        device.state = AccountTakeover.forgetting(own, missingFrom: Set(try device.all(BudgetGroup.self).map(\.id)))
    }

    @Test func keepingTheDataBackInTheFirstAccountDoesNotDuplicateIt() async throws {
        let origins = scratchOrigins()
        let (device, server, stateA, stateB) = try await backWithA(origins: origins)
        let before = try device.all(Transaction.self).count
        try keepBack(device, user: UUID(), own: stateA, others: stateB, origins: origins)
        let report = try await device.sync()
        #expect(report.problems.isEmpty)
        #expect(try device.all(BudgetGroup.self).count == 1)
        #expect(try device.all(Transaction.self).count == before)
        #expect(try device.all(Budget.self).count == 1)
        #expect(try device.all(FixedCost.self).count == 1)
        #expect(try device.all(SavingsGoal.self).count == 1)
        #expect(try device.all(SavingsContribution.self).count == 1)
        // A holds one area with the original IDs, and nothing went to B.
        #expect(server.members.values.filter { $0 == ["a"] }.count == 1)
        #expect(Set(try device.all(BudgetGroup.self).map(\.id)) == areaKeys(stateA))
    }

    @Test func aBookingMadeOnTheCopyArrivesInTheFirstAccountOnce() async throws {
        let origins = scratchOrigins()
        let (device, _, stateA, stateB) = try await backWithA(origins: origins)
        let group = try #require(device.all(BudgetGroup.self).first)
        let budget = try #require(device.all(Budget.self).first)
        device.context.insert(Transaction(title: "Neu", amount: 7, budget: budget, group: group))
        try device.context.save()
        let before = try device.all(Transaction.self).count
        try keepBack(device, user: UUID(), own: stateA, others: stateB, origins: origins)
        try await device.sync()
        #expect(try device.all(Transaction.self).count == before)
        #expect(try device.all(BudgetGroup.self).count == 1)
        #expect(try device.all(Transaction.self).contains { $0.title == "Neu" })
    }

    @Test func goingOnToTheSecondAccountAgainDoesNotDuplicateItEither() async throws {
        let origins = scratchOrigins()
        let userB = UUID()
        let (device, server, stateA, stateB) = try await backWithA(origins: origins, userB: userB)
        let before = try device.all(Transaction.self).count
        try keepBack(device, user: UUID(), own: stateA, others: stateB, origins: origins)
        try await device.sync()
        let stateAAfter = device.state

        // And once more to B, which still holds its copy.
        server.account = "b"
        device.state = stateB
        try keepBack(device, user: userB, own: stateB, others: stateAAfter, origins: origins)
        let report = try await device.sync()
        #expect(report.problems.isEmpty)
        #expect(try device.all(BudgetGroup.self).count == 1)
        #expect(try device.all(Transaction.self).count == before)
        #expect(server.members.values.filter { $0 == ["b"] }.count == 1)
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
