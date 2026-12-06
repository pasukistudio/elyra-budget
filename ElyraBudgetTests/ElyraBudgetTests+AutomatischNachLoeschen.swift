import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func pauseDefaults() -> UserDefaults {
        let name = "AutomaticSyncPause.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// Deleting the account pauses the automatic sync. Afterwards the next
    /// account has to sync by itself again; it stayed off before.
    @Test func automaticSyncIsBackAfterTheAccountWasDeleted() async throws {
        let defaults = pauseDefaults()
        defaults.set(true, forKey: SyncCoordinator.automaticKey)
        var duringWork: Bool?
        try await AutomaticSyncPause.during(defaults) {
            duringWork = defaults.bool(forKey: SyncCoordinator.automaticKey)
        }
        #expect(duringWork == false)
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey))
    }

    @Test func automaticSyncIsBackWhenDeletingFails() async {
        struct Failed: Error {}
        let defaults = pauseDefaults()
        defaults.set(true, forKey: SyncCoordinator.automaticKey)
        await #expect(throws: Failed.self) {
            try await AutomaticSyncPause.during(defaults) { throw Failed() }
        }
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey))
    }

    @Test func automaticSyncStaysOffWhenItWasOff() async throws {
        let defaults = pauseDefaults()
        try await AutomaticSyncPause.during(defaults) {}
        #expect(!defaults.bool(forKey: SyncCoordinator.automaticKey))
    }
}
