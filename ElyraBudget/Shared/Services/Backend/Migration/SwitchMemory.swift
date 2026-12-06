// Account feature: built where ACCOUNT is set (see the project settings).
#if ACCOUNT
import Foundation
import Security
import SwiftData
import os

/// A note about the switch that outlives the app's own data.
struct SwitchMarker {
    var isSet: () -> Bool
    var set: () -> Void

    /// The keychain stays when the app is deleted and, with iCloud Keychain,
    /// reaches a new iPhone.
    static let keychain: SwitchMarker = {
        var item: [CFString: Any] {
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: "elyraBudget.switch",
                kSecAttrAccount: "iCloudEnded"
            ]
        }
        return SwitchMarker(
            isSet: {
                var query = item
                query[kSecAttrSynchronizable] = kSecAttrSynchronizableAny
                return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
            },
            set: {
                var query = item
                query[kSecAttrSynchronizable] = true
                query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
                query[kSecValueData] = Data("1".utf8)
                let status = SecItemAdd(query as CFDictionary, nil)
                if status != errSecSuccess && status != errSecDuplicateItem {
                    AppLogger.persistence.error("Umstellung konnte nicht gemerkt werden: \(status)")
                }
            }
        )
    }()
}

/// Keeps a reinstall or a new iPhone from going back to the old iCloud data.
enum SwitchMemory {
    /// The data still has to come from the account.
    static let restorePendingKey = "elyraBudget.migration.restorePending"
    /// The data came from the account, so there is nothing to set up.
    static let restoredKey = "elyraBudget.migration.restored"

    /// Runs before the store is opened. The app no longer uses iCloud: every
    /// install runs with the account only. The note about an earlier switch
    /// only counts without a local store: a reinstalled or new device takes
    /// its data from the account.
    static func prepare(
        storeExists: Bool,
        defaults: UserDefaults,
        marker: SwitchMarker
    ) {
        if SwitchStage.isSwitchedFromICloud(defaults) {
            marker.set()
        } else if !storeExists && marker.isSet() {
            defaults.set(true, forKey: SwitchStage.iCloudEndedKey)
            defaults.set(true, forKey: restorePendingKey)
        } else if !SwitchStage.isAccountOnly(defaults) {
            // The data stays on the device and goes into the account with the
            // first sign-in.
            SwitchStage.startAccountOnly(defaults)
        }
    }

    static func prepareForLaunch() {
        guard AppRuntimeConfiguration.isCloudKitEnabled() else { return }
        let store = ModelConfiguration("ElyraBudget").url
        let defaults = UserDefaults.standard
        StoreSnapshot.backUpOnce(
            store: store,
            to: URL.documentsDirectory.appending(path: "Sicherungen"),
            defaults: defaults
        )
        prepare(
            storeExists: FileManager.default.fileExists(atPath: store.path),
            defaults: defaults,
            marker: .keychain
        )
    }
}

/// A copy of the store files, made once before the first launch without
/// iCloud. Whatever happens next, the data as it was stays.
enum StoreSnapshot {
    static let doneKey = "elyraBudget.migration.storeBackedUp"
    static let folderName = "Speicher-vor-Umstellung"

    /// Copies the store with its side files. Without a store there is nothing
    /// to copy. A failed copy is tried again at the next launch.
    @discardableResult
    static func backUpOnce(
        store: URL,
        to directory: URL,
        defaults: UserDefaults,
        fileManager: FileManager = .default
    ) -> Bool {
        guard !defaults.bool(forKey: doneKey) else { return false }
        guard fileManager.fileExists(atPath: store.path) else {
            defaults.set(true, forKey: doneKey)
            return false
        }
        let target = directory.appending(path: folderName)
        do {
            try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm"] {
                let source = URL(fileURLWithPath: store.path + suffix)
                guard fileManager.fileExists(atPath: source.path) else { continue }
                let copy = target.appending(path: source.lastPathComponent)
                if fileManager.fileExists(atPath: copy.path) { try fileManager.removeItem(at: copy) }
                try fileManager.copyItem(at: source, to: copy)
            }
            defaults.set(true, forKey: doneKey)
            return true
        } catch {
            AppLogger.persistence.error("Speicher konnte nicht gesichert werden: \(error.localizedDescription)")
            return false
        }
    }
}

/// Fills an empty device from the account.
@MainActor
enum AccountRestore {
    enum Outcome: Equatable {
        case restored
        /// The account holds nothing.
        case empty
        case failed([String])
    }

    static func run(
        context: ModelContext,
        backend: any SyncBackend,
        loadState: @escaping () -> SyncState,
        saveState: @escaping (SyncState) throws -> Void,
        defaults: UserDefaults
    ) async throws -> Outcome {
        guard try await !backend.householdIDs().isEmpty else { return .empty }
        let report = try await SyncEngine(
            context: context,
            backend: backend,
            loadState: loadState,
            saveState: saveState
        ).sync()
        guard report.problems.isEmpty else { return .failed(report.problems) }
        try context.save()
        SwitchStage.markCompleted(defaults)
        defaults.set(true, forKey: SyncCoordinator.automaticKey)
        defaults.set(true, forKey: SwitchMemory.restoredKey)
        defaults.set(false, forKey: SwitchMemory.restorePendingKey)
        return .restored
    }
}
#endif
