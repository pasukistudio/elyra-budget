import os
import UserNotifications

/// Says that a payment was noted. The dialog of the shortcut is not shown for an
/// automation. A tap opens the app, which then shows the queued booking.
enum PaymentNotification {
    static func identifier(for id: UUID) -> String { "payment-\(id.uuidString)" }

    static func request(for entry: PaymentQueue.Entry) -> UNNotificationRequest {
        let payment = PaymentPrefill(entry: entry)
        // Only an amount the editor can read; anything else stays out.
        let amount = payment.amount.value == nil ? "" : payment.amountText
        let merchant = payment.title

        let content = UNMutableNotificationContent()
        content.title = switch (amount.isEmpty, merchant.isEmpty) {
        case (false, false): String(localized: "\(amount) bei \(merchant) vorgemerkt")
        case (false, true): String(localized: "\(amount) vorgemerkt")
        case (true, false): String(localized: "Zahlung bei \(merchant) vorgemerkt")
        case (true, true): String(localized: "Zahlung vorgemerkt")
        }
        content.body = String(localized: "Tippen, um die Buchung zu prüfen und zu speichern.")
        content.sound = .default
        content.threadIdentifier = "bookings"
        return UNNotificationRequest(identifier: identifier(for: entry.id), content: content, trigger: nil)
    }

    /// Never asks for the permission: the action runs in the background. Without
    /// it, or with the app in front where the editor opens at once, nothing is
    /// sent and the payment stays queued all the same.
    static func post(
        _ entry: PaymentQueue.Entry,
        appIsActive: Bool,
        status: () async -> UNAuthorizationStatus = {
            await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        },
        add: (UNNotificationRequest) async throws -> Void = {
            try await UNUserNotificationCenter.current().add($0)
        }
    ) async {
        guard !appIsActive else { return }
        let status = await status()
        guard status == .authorized || status == .provisional else { return }
        do {
            try await add(request(for: entry))
        } catch {
            AppLogger.persistence.error("Mitteilung zur Zahlung nicht gesendet: \(error)")
        }
    }
}
