import Foundation
import UserNotifications

/// Without a delegate iOS drops a notification that arrives while the app is
/// open. Most of the app's notifications are sent right when the app plans
/// them, so they would never be seen.
final class AppNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppNotificationPresenter()

    /// How a notification is shown while the app is open.
    nonisolated static let foregroundOptions: UNNotificationPresentationOptions = [.banner, .list, .sound]

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        Self.foregroundOptions
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // Opening the app is all a tap does.
    }
}
