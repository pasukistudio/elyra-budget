import Foundation
import OSLog
import UserNotifications

enum FixedCostNotificationScheduler {
    private static let identifierPrefix = "fixed-cost-due-"
    private static let reminderHour = 9

    static func requestAuthorizationIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()

        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound])
            } catch {
                AppLogger.persistence.error(
                    "Berechtigung für Fixkosten-Erinnerungen konnte nicht angefragt werden: \(error)"
                )
                return false
            }
        case .denied, .ephemeral:
            return false
        @unknown default:
            return false
        }
    }

    /// The reminders of the next year, soonest first.
    static func plannedRequests(
        fixedCosts: [FixedCost],
        transactions: [Transaction],
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        quietHours: QuietHours = .stored()
    ) -> [(date: Date, request: UNNotificationRequest)] {
        let bookedMarkers = Set(
            transactions.compactMap { transaction -> String? in
                guard let fixedCostID = transaction.fixedCostID,
                      let occurrenceDate = transaction.fixedCostOccurrenceDate else {
                    return nil
                }
                return FixedCostScheduler.marker(
                    for: fixedCostID,
                    date: occurrenceDate,
                    calendar: calendar
                )
            }
        )

        let horizon = calendar.date(
            byAdding: .year,
            value: 1,
            to: now
        ) ?? now
        var requests: [(date: Date, request: UNNotificationRequest)] = []

        for fixedCost in fixedCosts {
            // A pause is not checked here: the dates during the pause are
            // left out below, those after its end keep their reminder.
            guard !fixedCost.automaticBooking,
                  fixedCost.reminderEnabled else {
                continue
            }

            let occurrences = fixedCost.plannedPayments(
                from: now,
                through: horizon,
                transactions: transactions,
                calendar: calendar
            ).map(\.date)

            for occurrence in occurrences {
                let marker = FixedCostScheduler.marker(
                    for: fixedCost.id,
                    date: occurrence,
                    calendar: calendar
                )
                guard !bookedMarkers.contains(marker),
                      let notificationDate = reminderDate(
                        for: occurrence,
                        now: now,
                        calendar: calendar,
                        quietHours: quietHours
                      ) else {
                    continue
                }

                let content = UNMutableNotificationContent()
                content.title = String(localized: "Fixkosten fällig")
                content.body = fixedCost.title.isEmpty
                    ? String(localized: "Eine manuelle Fixkostenbuchung ist heute fällig.")
                    : String(localized: "\(fixedCost.title) ist heute fällig.")
                content.sound = .default
                content.threadIdentifier = "fixed-costs"
                content.categoryIdentifier = "fixed-costs"

                let trigger = UNCalendarNotificationTrigger(
                    dateMatching: calendar.dateComponents(
                        [.year, .month, .day, .hour, .minute],
                        from: notificationDate
                    ),
                    repeats: false
                )
                let identifier = "\(identifierPrefix)\(fixedCost.id.uuidString)-\(dayKey(for: occurrence, calendar: calendar))"
                let request = UNNotificationRequest(
                        identifier: identifier,
                        content: content,
                        trigger: trigger
                    )
                requests.append((date: notificationDate, request: request))
            }
        }
        return requests.sorted { $0.date < $1.date }
    }

    /// `limit` is how many reminders may be scheduled, the soonest ones. Without
    /// it, what savings reminders already use is left free.
    static func reschedule(
        fixedCosts: [FixedCost],
        transactions: [Transaction],
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        limit: Int? = nil,
        quietHours: QuietHours = .stored()
    ) async {
        let center = UNUserNotificationCenter.current()
        let pendingRequests = await pendingNotificationRequests(from: center)
        let oldIdentifiers = pendingRequests
            .map { $0.identifier }
            .filter { $0.hasPrefix(identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: oldIdentifiers)

        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional else {
            return
        }

        let savingsInUse = pendingRequests
            .filter { $0.identifier.hasPrefix(NotificationPlanning.savingsPrefix) }
            .count
        let allowed = limit ?? max(NotificationPlanning.reminderCapacity - savingsInUse, 0)
        let requests = plannedRequests(
            fixedCosts: fixedCosts,
            transactions: transactions,
            now: now,
            calendar: calendar,
            quietHours: quietHours
        )

        for entry in requests.prefix(allowed) {
            do {
                try await center.add(entry.request)
            } catch {
                AppLogger.persistence.error(
                    "Fixkosten-Erinnerung konnte nicht geplant werden: \(error)"
                )
            }
        }
    }

    private static func pendingNotificationRequests(
        from center: UNUserNotificationCenter
    ) async -> [UNNotificationRequest] {
        await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { requests in
                continuation.resume(returning: requests)
            }
        }
    }

    static func reminderDate(
        for occurrence: Date,
        now: Date,
        calendar: Calendar,
        quietHours: QuietHours = .off
    ) -> Date? {
        guard let date = calendar.date(
            bySettingHour: reminderHour,
            minute: 0,
            second: 0,
            of: occurrence
        ) else {
            return nil
        }

        return date > now ? quietHours.deliveryDate(for: date, calendar: calendar) : nil
    }

    private static func dayKey(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }
}
