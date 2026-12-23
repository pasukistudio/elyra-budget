import Foundation
import Security
import Supabase
import SwiftData
import os

/// A note about the account that outlives the app's own data.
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

/// Remembers across reinstalls that the account holds the data.
enum SwitchMemory {
    /// The data still has to come from the account.
    static let restorePendingKey = "elyraBudget.migration.restorePending"
    /// The data came from the account, so there is nothing to set up.
    static let restoredKey = "elyraBudget.migration.restored"

    /// Runs before the store is opened. Every install runs with the account
    /// only. The note about an earlier sign-in only counts without a local
    /// store: a reinstalled or new device takes its data from the account.
    static func prepare(
        storeExists: Bool,
        defaults: UserDefaults,
        marker: SwitchMarker,
        hasSession: @autoclosure () -> Bool = false,
        hasSynced: @autoclosure () -> Bool = false
    ) {
        // Without a store there is nothing from an earlier version to carry
        // over: new areas are made with the right currency, and areas coming
        // from the account keep the currency the account holds.
        if !storeExists {
            defaults.set(true, forKey: BudgetGroupMigration.areaCurrencyKey)
        }
        if AccountState.hasUsedAccount(defaults) {
            marker.set()
            // Started fresh with an earlier version, which left the automatic
            // sync off for good. A setting the person chose stays. A sign-in
            // that is still stored but never synced here stays off too: the
            // sync would put the account's data into the app that started
            // empty, without being asked.
            if storeExists, !AccountState.isAccountOnly(defaults),
               !defaults.bool(forKey: AccountState.completedKey),
               !defaults.bool(forKey: restorePendingKey),
               defaults.object(forKey: SyncCoordinator.automaticKey) == nil,
               !hasSession() || hasSynced() {
                AccountState.startAccountOnly(defaults)
            }
        } else if !storeExists && marker.isSet() {
            defaults.set(true, forKey: AccountState.iCloudEndedKey)
            defaults.set(true, forKey: restorePendingKey)
        } else if !AccountState.isAccountOnly(defaults) {
            // The data stays on the device and goes into the account with the
            // first sign-in.
            AccountState.startAccountOnly(defaults)
        }
    }

    /// "Ohne meine Daten neu anfangen": from here on like a new install, so
    /// the account syncs by itself after a later sign-in.
    static func startFresh(_ defaults: UserDefaults = .standard) {
        AccountState.startAccountOnly(defaults)
        defaults.set(false, forKey: restorePendingKey)
    }

    static func prepareForLaunch() {
        guard AppRuntimeConfiguration.usesPersistentStore() else { return }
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
            marker: .keychain,
            hasSession: BackendClient.shared.auth.currentSession != nil,
            hasSynced: !SyncStateStore.all().isEmpty
        )
    }
}

/// A copy of the store files, made once before the first launch of this
/// version. Whatever happens next, the data as it was stays.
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
        // The areas have the currency of the account. Taking over the own
        // currency afterwards would overwrite it, for everyone in a shared area.
        defaults.set(true, forKey: BudgetGroupMigration.areaCurrencyKey)
        AccountState.markCompleted(defaults)
        defaults.set(true, forKey: SyncCoordinator.automaticKey)
        defaults.set(true, forKey: SwitchMemory.restoredKey)
        defaults.set(false, forKey: SwitchMemory.restorePendingKey)
        return .restored
    }
}
