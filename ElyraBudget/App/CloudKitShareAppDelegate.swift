import CloudKit
import Foundation
import os

#if os(iOS)
import UIKit

final class CloudKitShareAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        // Pushes of SwiftData's own CloudKit mirroring are handled by the
        // system; only react to the subscriptions registered for shared areas.
        guard let notification = CKNotification(fromRemoteNotificationDictionary: userInfo),
              let subscriptionID = notification.subscriptionID,
              CloudKitSharedAreaService.isSharedAreaSubscription(subscriptionID) else {
            completionHandler(.noData)
            return
        }
        NotificationCenter.default.post(name: .elyraSharedAreaRemoteChange, object: nil)
        completionHandler(.newData)
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
        configuration.delegateClass = CloudKitShareSceneDelegate.self
        return configuration
    }

    func application(
        _ application: UIApplication,
        userDidAcceptCloudKitShareWith metadata: CKShare.Metadata
    ) {
        Self.accept(metadata: metadata)
    }

    static func accept(metadata: CKShare.Metadata) {
        #if ACCOUNT
        // After the switch nothing comes from iCloud any more. Accepting would
        // join the old share without anything showing up in the app.
        guard OldICloudInvitation.accepts(iCloudEnded: SwitchStage.isICloudEnded()) else {
            NotificationCenter.default.post(name: OldICloudInvitation.declined, object: nil)
            return
        }
        #endif
        guard let recordID = metadata.hierarchicalRootRecordID else {
            AppLogger.persistence.error("CloudKit-Bereich enthält keine Root-Record-ID.")
            return
        }
        let defaults = UserDefaults.standard
        defaults.set(recordID.recordName, forKey: "elyraBudget.pendingCloudKitShare.recordName")
        defaults.set(recordID.zoneID.zoneName, forKey: "elyraBudget.pendingCloudKitShare.zoneName")
        defaults.set(recordID.zoneID.ownerName, forKey: "elyraBudget.pendingCloudKitShare.ownerName")

        let operation = CKAcceptSharesOperation(shareMetadatas: [metadata])
        operation.acceptSharesResultBlock = { result in
            if case .failure(let error) = result {
                AppLogger.persistence.error("CloudKit-Bereich konnte nicht angenommen werden: \(error.localizedDescription)")
                defaults.set(true, forKey: "elyraBudget.pendingCloudKitShare.failed")
            } else {
                defaults.set(false, forKey: "elyraBudget.pendingCloudKitShare.failed")
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: .elyraBudgetCloudKitShareAccepted,
                        object: nil
                    )
                }
            }
        }
        CKContainer(identifier: CloudKitSharedAreaService.containerIdentifier)
            .add(operation)
    }
}

final class CloudKitShareSceneDelegate: UIResponder, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata
    ) {
        CloudKitShareAppDelegate.accept(metadata: cloudKitShareMetadata)
    }
}
#endif
