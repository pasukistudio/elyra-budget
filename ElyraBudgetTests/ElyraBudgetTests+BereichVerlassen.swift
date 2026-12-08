import Foundation
import Supabase
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// Leaving ends the access. If what is still unsent did not reach the
    /// server, the area must stay as it is, or those changes are lost.
    @Test func leavingAnAreaStopsWhenTheSyncFailed() async {
        var removed = false
        do {
            try await AreaMembers.leave(
                UUID(),
                area: UUID(),
                sync: { false },
                remove: { _, _ in removed = true }
            )
            Issue.record("Leaving must not go through after a failed sync.")
        } catch {
            #expect(error as? AreaMemberError == .notSynced)
        }
        #expect(!removed)
    }

    @Test func leavingAnAreaHappensAfterASuccessfulSync() async throws {
        var steps: [String] = []
        let member = UUID()
        let area = UUID()
        var removedPair: (UUID, UUID)?
        try await AreaMembers.leave(
            member,
            area: area,
            sync: { steps.append("sync"); return true },
            remove: { removedPair = ($0, $1); steps.append("remove") }
        )
        #expect(steps == ["sync", "remove"])
        #expect(removedPair?.0 == member)
        #expect(removedPair?.1 == area)
    }

    @Test func testsNeverTalkToTheRealServer() {
        #expect(BackendClient.url.host() == "tests.invalid")
        #expect(BackendClient.shared.auth.currentSession == nil)
    }

    @Test func syncAndWaitReportsFailureWithoutASession() async throws {
        let container = try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, Transaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let ok = await SyncCoordinator.shared.syncAndWait(container.mainContext)
        #expect(!ok)
        withExtendedLifetime(container) {}
    }
}
