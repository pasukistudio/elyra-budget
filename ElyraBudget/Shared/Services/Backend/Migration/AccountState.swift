#if ACCOUNT
import Foundation

/// What this install remembers about its account. The keys keep their old
/// names: devices that ran an earlier version have them set.
enum AccountState {
    /// Signed in once and synced: the account carries the data from here on.
    static let completedKey = "elyraBudget.migration.completed"

    /// Set once and never taken back, also after signing out or deleting the
    /// account: the data lives on the device and in the account only.
    static let iCloudEndedKey = "elyraBudget.migration.iCloudEnded"

    /// The install runs without any other sync: the account syncs by itself
    /// once the person signs in.
    static let accountOnlyKey = "elyraBudget.migration.accountOnly"

    static var isCompleted: Bool { UserDefaults.standard.bool(forKey: completedKey) }

    static func isAccountOnly(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: accountOnlyKey)
    }

    /// Signed in to an account at some point, as opposed to a plain install.
    static func hasUsedAccount(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: iCloudEndedKey) || defaults.bool(forKey: completedKey)
    }

    /// Decided once, on the first launch. The account syncs by itself as soon
    /// as the person signs in.
    static func startAccountOnly(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: accountOnlyKey)
        defaults.set(true, forKey: SyncCoordinator.automaticKey)
    }

    /// First sign-in of an install: from here on it counts as synced,
    /// including the note for a reinstall.
    static func adoptAccountIfNew(_ defaults: UserDefaults = .standard) {
        guard isAccountOnly(defaults), !defaults.bool(forKey: completedKey) else { return }
        markCompleted(defaults)
    }

    static func markCompleted(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: iCloudEndedKey)
        defaults.set(true, forKey: completedKey)
        // Tests use their own defaults and must not leave a note behind.
        if defaults === UserDefaults.standard {
            SwitchMarker.keychain.set()
        }
    }

    /// The account is gone: the next sign-in is a first one again.
    static func forgetAccount(_ defaults: UserDefaults = .standard) {
        // Installs from before the second key existed.
        if defaults.bool(forKey: completedKey) {
            defaults.set(true, forKey: iCloudEndedKey)
        }
        defaults.set(false, forKey: completedKey)
    }
}
#endif
