import Foundation
import Testing
@testable import ElyraBudget

/// "Ohne meine Daten neu anfangen" must not leave the automatic sync off for good.
@MainActor
extension ElyraBudgetTests {
    private func reinstalled(_ name: String) throws -> (UserDefaults, SwitchMarker) {
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let marker = SwitchMarker(isSet: { true }, set: {})
        SwitchMemory.prepare(storeExists: false, defaults: defaults, marker: marker)
        #expect(defaults.bool(forKey: SwitchMemory.restorePendingKey))
        return (defaults, marker)
    }

    @Test func startingFreshSyncsByItselfAfterALaterSignIn() throws {
        let name = "Fresh-\(UUID().uuidString)"
        let (defaults, _) = try reinstalled(name)
        defer { defaults.removePersistentDomain(forName: name) }

        SwitchMemory.startFresh(defaults)
        #expect(!defaults.bool(forKey: SwitchMemory.restorePendingKey))
        AccountState.adoptAccountIfNew(defaults)
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey))
        #expect(defaults.bool(forKey: AccountState.completedKey))
    }

    /// Installs that started fresh with an earlier version.
    @Test func anEarlierFreshStartIsRepairedAtTheNextLaunch() throws {
        let name = "Stuck-\(UUID().uuidString)"
        let (defaults, marker) = try reinstalled(name)
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: SwitchMemory.restorePendingKey)

        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey))
        #expect(AccountState.isAccountOnly(defaults))
    }

    /// Still signed in from before and never synced since: switching the sync
    /// on would bring the account's data into the app that started empty.
    @Test(arguments: [false, true])
    func theRepairNeverSyncsASessionThatHasNotSynced(hasSynced: Bool) throws {
        let name = "Session-\(UUID().uuidString)"
        let (defaults, marker) = try reinstalled(name)
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: SwitchMemory.restorePendingKey)

        SwitchMemory.prepare(
            storeExists: true, defaults: defaults, marker: marker,
            hasSession: true, hasSynced: hasSynced
        )
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey) == hasSynced)
        #expect(AccountState.isAccountOnly(defaults) == hasSynced)
    }

    @Test func aChosenSettingAndAnOpenRestoreStayAsTheyAre() throws {
        let name = "Chosen-\(UUID().uuidString)"
        let (defaults, marker) = try reinstalled(name)
        defer { defaults.removePersistentDomain(forName: name) }

        // Not decided yet on "Willkommen zurück".
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(defaults.object(forKey: SyncCoordinator.automaticKey) == nil)

        // Switched off by the person.
        defaults.set(false, forKey: SwitchMemory.restorePendingKey)
        defaults.set(false, forKey: SyncCoordinator.automaticKey)
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(!defaults.bool(forKey: SyncCoordinator.automaticKey))
    }
}
