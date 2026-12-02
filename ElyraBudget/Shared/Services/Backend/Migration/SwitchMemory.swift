// Account feature: built where ACCOUNT is set (see the project settings).
#if ACCOUNT
import CloudKit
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

    /// Runs before the store is opened. The note only counts without a local
    /// store: a device that still has its data keeps using iCloud until it
    /// switches itself.
    /// A new user has no store, no note and nothing in iCloud: they start with
    /// the account only. Without an answer from iCloud they count as new.
    static func prepare(
        storeExists: Bool,
        defaults: UserDefaults,
        marker: SwitchMarker,
        iCloudHasData: () -> Bool = { true }
    ) {
        if SwitchStage.isSwitchedFromICloud(defaults) {
            marker.set()
        } else if !storeExists && marker.isSet() {
            defaults.set(true, forKey: SwitchStage.iCloudEndedKey)
            defaults.set(true, forKey: restorePendingKey)
        } else if !storeExists && !SwitchStage.isAccountOnly(defaults) && !iCloudHasData() {
            SwitchStage.startAccountOnly(defaults)
        }
    }

    static func prepareForLaunch() {
        guard AppRuntimeConfiguration.isCloudKitEnabled() else { return }
        let store = ModelConfiguration("ElyraBudget").url
        prepare(
            storeExists: FileManager.default.fileExists(atPath: store.path),
            defaults: .standard,
            marker: .keychain,
            iCloudHasData: { ICloudData.exists() }
        )
    }
}

/// Whether this Apple ID has used the app with iCloud before.
enum ICloudData {
    private static let zoneName = "com.apple.coredata.cloudkit.zone"

    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set(_ newValue: Bool) { lock.lock(); value = newValue; lock.unlock() }
        func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// Only asked on the very first launch, so waiting briefly is fine. No
    /// iCloud account, no answer in time or an error all mean: nothing there.
    static func exists(timeout: TimeInterval = 5) -> Bool {
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            defer { done.signal() }
            let container = CKContainer(identifier: "iCloud.de.pasukistudio.elyrabudget")
            do {
                guard try await container.accountStatus() == .available else { return }
                let zones = try await container.privateCloudDatabase.allRecordZones()
                answer.set(zones.contains { $0.zoneID.zoneName == zoneName })
            } catch {
                AppLogger.persistence.error("iCloud-Daten konnten nicht geprüft werden: \(error.localizedDescription)")
            }
        }
        _ = done.wait(timeout: .now() + timeout)
        return answer.get()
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
