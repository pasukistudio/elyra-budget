import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func signInWithoutStoredSessionIsReportedInGerman() throws {
        try SessionNotStored.check(stored: true)
        #expect(throws: SessionNotStored.self) { try SessionNotStored.check(stored: false) }
        // The text reaches the screen as it is, not as the general fallback.
        let message = ServerMessage.german(SessionNotStored())
        #expect(message == SessionNotStored().errorDescription)
        #expect(message.contains("speichern"))
    }

    @Test func redeemingAnInvitationWaitsForTheRunningSync() async throws {
        let household = UUID()
        let other = UUID()
        let store = SyncStateStore(user: UUID())
        defer { store.remove() }
        var old = SyncState()
        old.households[SyncFormat.key(household)] = SyncState.Household()
        old.households[SyncFormat.key(other)] = SyncState.Household()
        try store.save(old)

        let coordinator = SyncCoordinator()
        var order: [String] = []
        // Stands for a sync that loaded its memory before and writes it back late.
        let running = Task {
            try await coordinator.exclusively {
                try await Task.sleep(for: .milliseconds(300))
                try store.save(old)
                order.append("sync")
            }
        }
        while !coordinator.isRunning { await Task.yield() }
        try await AccountService.redeem(
            ownArea: { nil },
            memberships: { [other] },
            accept: {
                order.append("accept")
                return household
            },
            isHere: { _ in true },
            memory: { store },
            coordinator: coordinator
        )
        try await running.value

        #expect(order == ["sync", "accept"])
        #expect(Array(store.load().households.keys) == [SyncFormat.key(other)])
    }

    @Test func accountDeletionRunsWithNoSyncBesideIt() async throws {
        let name = "WithoutSync-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: SyncCoordinator.automaticKey)

        let coordinator = SyncCoordinator()
        var order: [String] = []
        let running = Task {
            try await coordinator.exclusively {
                try await Task.sleep(for: .milliseconds(300))
                order.append("sync")
            }
        }
        while !coordinator.isRunning { await Task.yield() }
        try await AccountService.withoutSync(coordinator: coordinator, defaults: defaults) {
            #expect(coordinator.isRunning)
            #expect(!defaults.bool(forKey: SyncCoordinator.automaticKey))
            order.append("delete")
        }
        try await running.value

        #expect(order == ["sync", "delete"])
        #expect(!coordinator.isRunning)
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey))
    }

    @Test func unreadableDataIsNotTakenForNoData() throws {
        let name = "Unreadable-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let container = try ModelContainer(
            for: Schema([BudgetGroup.self, BudgetGroupMonthlyAllocation.self, Budget.self, Transaction.self,
                         FixedCost.self, SavingsGoal.self, SavingsContribution.self]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        defaults.set(true, forKey: AccountState.completedKey)
        struct Unreadable: Error {}

        let user = UUID()
        // No answer either way: the sync fails instead of running into the account unasked.
        #expect(throws: Unreadable.self) {
            _ = try AccountTakeover.holdsSync(
                user: user, context: container.mainContext, defaults: defaults,
                hasSyncMemory: false, otherAccountSynced: true, hasForeignAreas: false,
                readLocalData: { _ in throw Unreadable() }
            )
        }
        #expect(!AccountTakeover.isPending(for: user, defaults: defaults))
    }

    @Test func replacedChangesAreNamed() {
        #expect(SyncCoordinator.supersededNote(0).isEmpty)
        #expect(SyncCoordinator.supersededNote(1).first?.hasPrefix("Eine Änderung") == true)
        #expect(SyncCoordinator.supersededNote(3).first?.hasPrefix("3 Änderungen") == true)
    }
}
