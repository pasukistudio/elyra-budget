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

    /// The answer about iCloud is missing: asked again on a later launch.
    static let iCloudCheckPendingKey = "elyraBudget.migration.iCloudCheckPending"

    /// Runs before the store is opened. The note only counts without a local
    /// store: a device that still has its data keeps using iCloud until it
    /// switches itself.
    /// A new user has no store, no note and nothing in iCloud: they start with
    /// the account only. Only a clear answer from iCloud decides that. Without
    /// one (bad network, no reply in time, an error) nothing is remembered and
    /// the question is asked again on the next launch.
    static func prepare(
        storeExists: Bool,
        defaults: UserDefaults,
        marker: SwitchMarker,
        iCloudAnswer: () -> ICloudAnswer = { .unknown },
        hasICloudAccount: () -> Bool? = { nil }
    ) {
        if SwitchStage.isSwitchedFromICloud(defaults) {
            defaults.set(false, forKey: iCloudCheckPendingKey)
            marker.set()
        } else if !storeExists && marker.isSet() {
            defaults.set(false, forKey: iCloudCheckPendingKey)
            defaults.set(true, forKey: SwitchStage.iCloudEndedKey)
            defaults.set(true, forKey: restorePendingKey)
        } else if SwitchStage.isAccountOnly(defaults) {
            defaults.set(false, forKey: iCloudCheckPendingKey)
        } else if storeExists, !defaults.bool(forKey: iCloudCheckPendingKey), hasICloudAccount() == false {
            // An install that already has its data but no iCloud account never
            // had iCloud data to bring over: no transition page for it.
            SwitchStage.startAccountOnly(defaults)
        } else if !storeExists || defaults.bool(forKey: iCloudCheckPendingKey) {
            switch iCloudAnswer() {
            case .none:
                defaults.set(false, forKey: iCloudCheckPendingKey)
                SwitchStage.startAccountOnly(defaults)
            case .has:
                defaults.set(false, forKey: iCloudCheckPendingKey)
            case .unknown:
                defaults.set(true, forKey: iCloudCheckPendingKey)
            }
        }
    }

    static func prepareForLaunch() {
        guard AppRuntimeConfiguration.isCloudKitEnabled() else { return }
        let store = ModelConfiguration("ElyraBudget").url
        let defaults = UserDefaults.standard
        prepare(
            storeExists: FileManager.default.fileExists(atPath: store.path),
            defaults: defaults,
            marker: .keychain,
            iCloudAnswer: { ICloudData.check() },
            hasICloudAccount: { ICloudData.hasAccount() }
        )
    }
}

/// What iCloud said about earlier data of this Apple ID.
enum ICloudAnswer: Equatable {
    case has
    /// A clear answer: the account is there and holds no app data.
    case none
    /// No answer in time, an error, or no iCloud account to ask.
    case unknown
}

/// Whether this Apple ID has used the app with iCloud before.
enum ICloudData {
    private static let zoneName = "com.apple.coredata.cloudkit.zone"

    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var value = ICloudAnswer.unknown
        func set(_ newValue: ICloudAnswer) { lock.lock(); value = newValue; lock.unlock() }
        func get() -> ICloudAnswer { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// Whether an iCloud account is signed in on this device. Nil without a
    /// clear reply in time, which keeps everything as it is.
    static func hasAccount(timeout: TimeInterval = 2) -> Bool? {
        let answer = Atomic()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            defer { done.signal() }
            let status = try? await CKContainer(identifier: "iCloud.de.pasukistudio.elyrabudget").accountStatus()
            switch status {
            case .noAccount: answer.set(false)
            case .available: answer.set(true)
            default: break
            }
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        return answer.get()
    }

    private final class Atomic: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool?
        func set(_ newValue: Bool) { lock.lock(); value = newValue; lock.unlock() }
        func get() -> Bool? { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// The store is configured at launch, so the answer is needed before the
    /// first screen. The question runs on its own task and the caller waits
    /// only briefly. Only a reply counts: no answer in time and errors are
    /// `unknown` and are asked again later.
    static func check(timeout: TimeInterval = 5) -> ICloudAnswer {
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            defer { done.signal() }
            let container = CKContainer(identifier: "iCloud.de.pasukistudio.elyrabudget")
            do {
                switch try await container.accountStatus() {
                case .available:
                    let zones = try await container.privateCloudDatabase.allRecordZones()
                    answer.set(zones.contains { $0.zoneID.zoneName == zoneName } ? .has : .none)
                case .noAccount:
                    // Without iCloud there was never iCloud data on this device.
                    answer.set(.none)
                default:
                    break
                }
            } catch {
                AppLogger.persistence.error("iCloud-Daten konnten nicht geprüft werden: \(error.localizedDescription)")
            }
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return .unknown }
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
