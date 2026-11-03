import Foundation
import CloudKit
import SwiftData
import os

@MainActor
extension CloudKitSharedAreaService {
    // MARK: - Push subscriptions

    static let sharedDatabaseSubscriptionID = "elyra.sharedDatabaseChanges"
    static let ownedZoneSubscriptionID = "elyra.ownedSharedZoneChanges"
    static let subscriptionFlagPrefix = "elyraBudget.cloudKitSubscription."

    /// True for the silent pushes this service registers, so the app delegate
    /// can ignore pushes that belong to SwiftData's own CloudKit mirroring.
    static func isSharedAreaSubscription(_ subscriptionID: String) -> Bool {
        subscriptionID == sharedDatabaseSubscriptionID
            || subscriptionID == ownedZoneSubscriptionID
    }

    /// Registers silent pushes so a change made by the other participant
    /// reaches this device immediately instead of waiting for the next poll.
    /// Registration is idempotent and never throws; polling remains as the
    /// fallback when pushes are unavailable.
    func registerChangeSubscriptionsIfNeeded() async {
        #if os(iOS)
        let defaults = UserDefaults.standard
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true

        // Changes in areas shared WITH this account.
        let sharedKey = Self.subscriptionFlagPrefix + Self.sharedDatabaseSubscriptionID
        if !defaults.bool(forKey: sharedKey) {
            let subscription = CKDatabaseSubscription(
                subscriptionID: Self.sharedDatabaseSubscriptionID
            )
            subscription.notificationInfo = info
            do {
                _ = try await container.sharedCloudDatabase.save(subscription)
                defaults.set(true, forKey: sharedKey)
            } catch {
                AppLogger.persistence.error(
                    "Push-Abo für geteilte Bereiche fehlgeschlagen: \(error.localizedDescription)"
                )
            }
        }

        // Changes by participants in areas THIS account shares.
        let ownedKey = Self.subscriptionFlagPrefix + Self.ownedZoneSubscriptionID
        if !defaults.bool(forKey: ownedKey), Self.ownsAnySharedArea() {
            let subscription = CKRecordZoneSubscription(
                zoneID: zoneID,
                subscriptionID: Self.ownedZoneSubscriptionID
            )
            subscription.notificationInfo = info
            do {
                _ = try await container.privateCloudDatabase.save(subscription)
                defaults.set(true, forKey: ownedKey)
            } catch {
                AppLogger.persistence.error(
                    "Push-Abo für eigene geteilte Bereiche fehlgeschlagen: \(error.localizedDescription)"
                )
            }
        }
        #endif
    }

    static func ownsAnySharedArea() -> Bool {
        let prefix = sharedAreaPrefix
        return UserDefaults.standard.dictionaryRepresentation().contains { key, value in
            guard key.hasPrefix(prefix), (value as? Bool) == true,
                  let groupID = UUID(uuidString: String(key.dropFirst(prefix.count))) else {
                return false
            }
            return isSharedAreaOwner(groupID: groupID)
        }
    }

}
