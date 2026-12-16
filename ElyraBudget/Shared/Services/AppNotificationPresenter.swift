import Foundation
import UserNotifications

/// Without a delegate iOS drops a notification that arrives while the app is
/// open. Most of the app's notifications are sent right when the app plans
/// them, so they would never be seen.
final class AppNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppNotificationPresenter()

    /// How a notification is shown while the app is open.
    nonisolated static let foregroundOptions: UNNotificationPresentationOptions = [.banner, .list, .sound]

    // Both methods stay on the main actor: Swift calls the system's completion
    // handler where the method ran, and UIKit aborts the app off the main thread.

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // A receipt shared while the app stays in front, as in Split View, is
        // announced, but nothing becomes active again that would look for it.
        Task { await PaymentInbox.shared.collectReceipts() }
        return Self.foregroundOptions
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // Opening the app is all a tap does.
    }
}
