import Foundation
import OSLog
import SwiftData
import UserNotifications

enum AppNotificationScheduler {
    private static let budgetPrefix = "budget-warning-"
    private static let monthlyBudgetPrefix = "monthly-budget-reminder-"
    private static let savingsPrefix = NotificationPlanning.savingsPrefix
    private static let goalPrefix = "savings-goal-completed-"
    private static let failurePrefix = "automatic-booking-failure-"
    private static let summaryPrefix = "monthly-summary-"
    private static let forecastPrefix = "savings-forecast-risk-"
    private static let overduePrefix = "fixed-cost-overdue-"
    private static let unusualExpensePrefix = "unusual-expense-"
    private static let dailyDigestIdentifier = "daily-digest"
    private static let reminderHour = 9

    static func reschedule(
        fixedCosts: [FixedCost],
        savingsGoals: [SavingsGoal],
        budgets: [Budget],
        transactions: [Transaction],
        settings: UserSettings?,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        includesForecasts: Bool = true
    ) async {
        let preferences = NotificationPreferences(settings: settings)
        let quietHours = preferences.quietHours
        quietHours.store()

        // iOS keeps only 64 scheduled notifications: the soonest reminders of
        // fixed costs and savings contributions share what is left.
        let savingsPlan = preferences.savingsContributions
            ? plannedSavingsContributions(
                goals: savingsGoals, transactions: transactions,
                now: now, calendar: calendar, quietHours: quietHours
            )
            : []
        let fixedCostDates = FixedCostNotificationScheduler
            .plannedRequests(
                fixedCosts: fixedCosts, transactions: transactions,
                now: now, calendar: calendar, quietHours: quietHours
            )
            .map(\.date)
        let allowance = NotificationPlanning.allocate(
            fixedCosts: fixedCostDates,
            savings: savingsPlan.map(\.date),
            capacity: NotificationPlanning.reminderCapacity
        )
        await FixedCostNotificationScheduler.reschedule(
            fixedCosts: fixedCosts,
            transactions: transactions,
            now: now,
            calendar: calendar,
            limit: allowance.fixedCosts,
            quietHours: quietHours
        )

        let center = UNUserNotificationCenter.current()
        let pendingRequests = await pendingNotificationRequests(from: center)
        // Only what is rebuilt below. Notifications sent once (budget warnings,
        // overdue fixed costs, ...) are marked as sent when they are added; one
        // waiting for the end of the quiet hours would be lost if removed here.
        let removablePrefixes = [
            monthlyBudgetPrefix,
            savingsPrefix,
            dailyDigestIdentifier
        ]
        let currencyCode = preferences.currencyCode
        let oldIdentifiers = pendingRequests
            .map { $0.identifier }
            .filter { identifier in
                removablePrefixes.contains { identifier.hasPrefix($0) }
            }
        center.removePendingNotificationRequests(withIdentifiers: oldIdentifiers)

        let authorization = await center.notificationSettings().authorizationStatus
        guard authorization == .authorized || authorization == .provisional else {
            return
        }

        if preferences.budget {
            await scheduleMonthlyBudgetReminder(
                center: center,
                quietHours: quietHours
            )
            await scheduleBudgetWarnings(
                budgets: budgets,
                transactions: transactions,
                preferences: preferences,
                center: center,
                now: now,
                calendar: calendar
            )
        }

        for entry in savingsPlan.prefix(allowance.savings) {
            do {
                try await center.add(entry.request)
            } catch {
                AppLogger.persistence.error(
                    "Sparbeitragsbenachrichtigung konnte nicht geplant werden: \(error)"
                )
            }
        }

        if preferences.goalCompleted {
            await scheduleCompletedSavingsGoals(
                goals: savingsGoals,
                center: center
            )
        }

        if preferences.monthlySummary {
            await scheduleMonthlySummary(
                transactions: transactions,
                currencyCode: currencyCode,
                center: center,
                now: now,
                calendar: calendar
            )
        }

        if includesForecasts, preferences.forecastRisks {
            await scheduleForecastRisks(
                goals: savingsGoals,
                center: center,
                now: now,
                calendar: calendar
            )
        }

        if preferences.overdueFixedCosts {
            await scheduleOverdueFixedCosts(
                fixedCosts: fixedCosts,
                transactions: transactions,
                center: center,
                now: now,
                calendar: calendar
            )
        }

        if preferences.unusualExpenses {
            await scheduleUnusualExpenses(
                transactions: transactions,
                currencyCode: currencyCode,
                center: center,
                now: now,
                calendar: calendar
            )
        }

        if preferences.dailyDigest {
            await scheduleDailyDigest(
                transactions: transactions,
                currencyCode: currencyCode,
                center: center,
                now: now,
                calendar: calendar,
                quietHours: quietHours
            )
        }
    }

    /// Plans everything again from what is stored now, after the run before.
    /// Returns once it is planned.
    static func replan(from context: ModelContext, includesForecasts: Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            enqueue {
                await rescheduleStored(in: context, includesForecasts: includesForecasts)
                continuation.resume()
            }
        }
    }

    private static func rescheduleStored(in context: ModelContext, includesForecasts: Bool) async {
        let fixedCosts: [FixedCost]
        let savingsGoals: [SavingsGoal]
        let budgets: [Budget]
        let transactions: [Transaction]
        let settings: UserSettings?
        do {
            fixedCosts = try context.fetch(FetchDescriptor<FixedCost>())
            savingsGoals = try context.fetch(FetchDescriptor<SavingsGoal>())
            budgets = try context.fetch(FetchDescriptor<Budget>(sortBy: [SortDescriptor(\.sortOrder)]))
            transactions = try context.fetch(FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date)]))
            settings = try context.fetch(FetchDescriptor<UserSettings>()).first
        } catch {
            AppLogger.persistence.error(
                "Aktuelle Daten für Benachrichtigungen konnten nicht geladen werden: \(error)"
            )
            return
        }
        await reschedule(
            fixedCosts: fixedCosts,
            savingsGoals: savingsGoals,
            budgets: budgets,
            transactions: transactions,
            settings: settings,
            includesForecasts: includesForecasts
        )
    }

    // MARK: - One run at a time

    private static let runs = SerialRuns()

    /// Runs `work` after the run before it has finished. Two runs at once
    /// would both see a budget warning as not sent yet and send it twice.
    static func enqueue(_ work: @escaping () async -> Void) {
        runs.enqueue(work)
    }

    private static func scheduleMonthlyBudgetReminder(
        center: UNUserNotificationCenter,
        quietHours: QuietHours
    ) async {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Neuer Monat, neues Budget")
        content.body = String(localized: "Vergiss nicht, dein Monatsbudget für diesen Monat festzulegen.")
        content.sound = .default
        content.threadIdentifier = "budget"
        content.categoryIdentifier = "budget"

        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(
                day: 1,
                hour: quietHours.contains(hour: reminderHour) ? quietHours.end : reminderHour,
                minute: 0
            ),
            repeats: true
        )

        do {
            try await center.add(
                UNNotificationRequest(
                    identifier: monthlyBudgetPrefix + "recurring",
                    content: content,
                    trigger: trigger
                )
            )
        } catch {
            AppLogger.persistence.error(
                "Monatsbudget-Erinnerung konnte nicht geplant werden: \(error)"
            )
        }
    }

    static func scheduleAutomaticBookingFailure(
        message: String,
        enabled: Bool,
        now: Date = .now,
        center: UNUserNotificationCenter = .current()
    ) async {
        guard enabled else { return }
        let authorization = await center.notificationSettings().authorizationStatus
        guard authorization == .authorized || authorization == .provisional else { return }

        let identifier = "\(failurePrefix)\(dayKey(for: now, calendar: .autoupdatingCurrent))"
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Automatische Buchung fehlgeschlagen")
        content.body = message
        content.sound = .default
        content.threadIdentifier = "bookings"
        content.categoryIdentifier = "bookings"

        do {
            try await center.add(
                UNNotificationRequest(
                    identifier: identifier,
                    content: content,
                    trigger: immediateTrigger()
                )
            )
        } catch {
            AppLogger.persistence.error(
                "Buchungsfehlerbenachrichtigung konnte nicht geplant werden: \(error)"
            )
        }
    }

    private static func scheduleBudgetWarnings(
        budgets: [Budget],
        transactions: [Transaction],
        preferences: NotificationPreferences,
        center: UNUserNotificationCenter,
        now: Date,
        calendar: Calendar
    ) async {
        let warnings = NotificationPlanning.dueBudgetWarnings(
            budgets: budgets,
            transactions: transactions,
            defaultThresholds: (preferences.greenThreshold, preferences.orangeThreshold),
            now: now,
            calendar: calendar
        )
        guard !warnings.isEmpty else { return }

        // Several budgets at once give one notification, not a burst.
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Budgetwarnung")
        if let warning = warnings.first, warnings.count == 1 {
            content.body = String(localized: "\(warning.budgetName) hat \(warning.threshold) % des Monatsbudgets erreicht.")
        } else {
            content.body = String(localized: "\(NotificationPlanning.listed(warnings.map(\.budgetName))) haben ihre Warnschwelle erreicht.")
        }
        content.sound = .default
        content.threadIdentifier = "budget"
        content.categoryIdentifier = "budget"
        let request = UNNotificationRequest(
            identifier: "\(budgetPrefix)\(UUID().uuidString)",
            content: content,
            trigger: immediateTrigger()
        )
        do {
            try await center.add(request)
            // Once per budget, threshold and month.
            for key in warnings.flatMap({ $0.coveredKeys.isEmpty ? [$0.key] : $0.coveredKeys }) {
                UserDefaults.standard.set(true, forKey: key)
            }
        } catch {
            AppLogger.persistence.error(
                "Budgetwarnung konnte nicht geplant werden: \(error)"
            )
        }
    }

    /// Reminders for automatic savings contributions of the next year, soonest first.
    private static func plannedSavingsContributions(
        goals: [SavingsGoal],
        transactions: [Transaction],
        now: Date,
        calendar: Calendar,
        quietHours: QuietHours
    ) -> [(date: Date, request: UNNotificationRequest)] {
        NotificationPlanning.savingsReminders(
            goals: goals,
            transactions: transactions,
            now: now,
            calendar: calendar,
            quietHours: quietHours,
            reminderHour: reminderHour
        ).map { entry in
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Sparbeitrag steht an")
            content.body = entry.goal.name.isEmpty
                ? String(localized: "Ein automatischer Sparbeitrag wird heute gebucht.")
                : String(localized: "Der Sparbeitrag für \(entry.goal.name) wird heute gebucht.")
            content.sound = .default
            content.threadIdentifier = "savings"
            content.categoryIdentifier = "savings"
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: entry.reminder),
                repeats: false
            )
            let identifier = "\(savingsPrefix)\(entry.goal.id.uuidString)-\(dayKey(for: entry.occurrence, calendar: calendar))"
            return (
                date: entry.reminder,
                request: UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
            )
        }
    }


    private static func scheduleCompletedSavingsGoals(
        goals: [SavingsGoal],
        center: UNUserNotificationCenter
    ) async {
        for goal in goals where !goal.isArchived && goal.isCompleted {
            let key = "elyraBudget.notification.goal-completed.\(goal.id.uuidString)"
            guard !UserDefaults.standard.bool(forKey: key) else { continue }

            let content = UNMutableNotificationContent()
            content.title = String(localized: "Sparziel erreicht")
            content.body = goal.name.isEmpty
                ? String(localized: "Du hast dein Sparziel erreicht.")
                : String(localized: "Du hast dein Sparziel \(goal.name) erreicht.")
            content.sound = .default
            content.threadIdentifier = "savings"
            content.categoryIdentifier = "savings"
            do {
                try await center.add(
                    UNNotificationRequest(
                        identifier: "\(goalPrefix)\(goal.id.uuidString)",
                        content: content,
                        trigger: immediateTrigger()
                    )
                )
                UserDefaults.standard.set(true, forKey: key)
            } catch {
                AppLogger.persistence.error(
                    "Sparziel-Erfolgsmeldung konnte nicht geplant werden: \(error)"
                )
            }
        }
    }

    private static func scheduleMonthlySummary(
        transactions: [Transaction],
        currencyCode: String,
        center: UNUserNotificationCenter,
        now: Date,
        calendar: Calendar
    ) async {
        guard calendar.component(.day, from: now) == 1,
              let previousMonth = calendar.date(byAdding: .month, value: -1, to: now),
              let interval = calendar.dateInterval(of: .month, for: previousMonth) else {
            return
        }

        let previousTransactions = NotificationPlanning.transactions(transactions, in: interval, calendar: calendar)
        guard !previousTransactions.isEmpty else { return }
        let monthKey = dayKey(for: interval.start, calendar: calendar)
        let key = "elyraBudget.notification.monthly-summary.\(monthKey)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }


        let content = UNMutableNotificationContent()
        content.title = String(localized: "Dein Monatsüberblick")
        // Each area counts in its own currency: one total per currency.
        let expensesText = CurrencyTotals.text(of: previousTransactions, fallback: currencyCode) {
            NotificationPlanning.netExpenses($0)
        }
        let incomeText = CurrencyTotals.text(of: previousTransactions, fallback: currencyCode) { group in
            group.filter { $0.type == .income }.reduce(Decimal.zero) { $0 + $1.absoluteNotificationAmount }
        }
        content.body = String(localized: "Letzten Monat: Ausgaben \(expensesText), Einnahmen \(incomeText).")
        content.sound = .default
        content.threadIdentifier = "summary"
        content.categoryIdentifier = "summary"
        do {
            try await center.add(
                UNNotificationRequest(
                    identifier: "\(summaryPrefix)\(monthKey)",
                    content: content,
                    trigger: immediateTrigger()
                )
            )
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            AppLogger.persistence.error("Monatsüberblick konnte nicht geplant werden: \(error)")
        }
    }

    private static func scheduleForecastRisks(
        goals: [SavingsGoal],
        center: UNUserNotificationCenter,
        now: Date,
        calendar: Calendar
    ) async {
        for goal in goals where !goal.isArchived && !goal.isCompleted && goal.targetDate != nil {
            let forecast = SavingsGoalForecast.calculate(for: goal, asOf: now, calendar: calendar)
            guard forecast.isOnTrack == false else { continue }
            let targetKey = dayKey(for: goal.targetDate ?? now, calendar: calendar)
            let key = "elyraBudget.notification.forecast-risk.\(goal.id.uuidString).\(targetKey)"
            guard !UserDefaults.standard.bool(forKey: key) else { continue }

            let content = UNMutableNotificationContent()
            content.title = String(localized: "Sparziel-Prognose prüfen")
            content.body = goal.name.isEmpty
                ? String(localized: "Dein Sparziel wird voraussichtlich nicht rechtzeitig erreicht.")
                : String(localized: "\(goal.name) wird voraussichtlich nicht rechtzeitig erreicht.")
            content.sound = .default
            content.threadIdentifier = "savings"
            do {
                try await center.add(
                    UNNotificationRequest(
                        identifier: "\(forecastPrefix)\(goal.id.uuidString)",
                        content: content,
                        trigger: immediateTrigger()
                    )
                )
                UserDefaults.standard.set(true, forKey: key)
            } catch {
                AppLogger.persistence.error("Sparziel-Prognose konnte nicht geplant werden: \(error)")
            }
        }
    }

    private static func scheduleOverdueFixedCosts(
        fixedCosts: [FixedCost],
        transactions: [Transaction],
        center: UNUserNotificationCenter,
        now: Date,
        calendar: Calendar
    ) async {
        let today = calendar.startOfDay(for: now)
        let pending = FixedCostScheduler.pendingManualBookings(
            fixedCosts: fixedCosts,
            transactions: transactions,
            through: now,
            calendar: calendar
        )
        let due = pending
            .filter { $0.dueDate < today && $0.fixedCost.reminderEnabled }
            .map { item in
                (
                    item: item,
                    key: "elyraBudget.notification.overdue-fixed-cost.\(item.fixedCost.id.uuidString)."
                        + dayKey(for: item.dueDate, calendar: calendar)
                )
            }
            .filter { !UserDefaults.standard.bool(forKey: $0.key) }
        guard let first = due.first else { return }

        // Several open bookings give one notification, not one each.
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Fixkosten überfällig")
        let identifier: String
        if due.count == 1 {
            content.body = first.item.fixedCost.title.isEmpty
                ? String(localized: "Eine manuelle Fixkostenbuchung ist noch offen.")
                : String(localized: "\(first.item.fixedCost.title) ist noch nicht gebucht.")
            identifier = "\(overduePrefix)\(first.item.fixedCost.id.uuidString)-\(dayKey(for: first.item.dueDate, calendar: calendar))"
        } else {
            content.body = String(localized: "\(due.count) manuelle Fixkostenbuchungen sind noch offen.")
            identifier = "\(overduePrefix)several-\(dayKey(for: now, calendar: calendar))"
        }
        content.sound = .default
        content.threadIdentifier = "fixed-costs"
        do {
            try await center.add(
                UNNotificationRequest(
                    identifier: identifier,
                    content: content,
                    trigger: immediateTrigger()
                )
            )
            for entry in due {
                UserDefaults.standard.set(true, forKey: entry.key)
            }
        } catch {
            AppLogger.persistence.error("Überfällige Fixkostenmeldung konnte nicht geplant werden: \(error)")
        }
    }

    private static func scheduleUnusualExpenses(
        transactions: [Transaction],
        currencyCode: String,
        center: UNUserNotificationCenter,
        now: Date,
        calendar: Calendar
    ) async {
        let due = NotificationPlanning
            .unusualExpenses(
                transactions: transactions, now: now, calendar: calendar,
                fallbackCurrency: currencyCode
            )
            .map { transaction in
                (
                    transaction: transaction,
                    key: "elyraBudget.notification.unusual-expense.\(transaction.createdAt.timeIntervalSinceReferenceDate)"
                )
            }
            .filter { !UserDefaults.standard.bool(forKey: $0.key) }
        guard let first = due.first else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Ungewöhnlich hohe Ausgabe")
        content.body = due.count == 1
            ? String(localized: "\(first.transaction.title) ist deutlich höher als deine üblichen Ausgaben.")
            : String(localized: "\(due.count) Ausgaben sind deutlich höher als deine üblichen Ausgaben.")
        content.sound = .default
        content.threadIdentifier = "transactions"
        content.categoryIdentifier = "transactions"
        do {
            try await center.add(
                UNNotificationRequest(
                    identifier: "\(unusualExpensePrefix)\(first.transaction.createdAt.timeIntervalSinceReferenceDate)",
                    content: content,
                    trigger: immediateTrigger()
                )
            )
            for entry in due {
                UserDefaults.standard.set(true, forKey: entry.key)
            }
        } catch {
            AppLogger.persistence.error("Ausgabenwarnung konnte nicht geplant werden: \(error)")
        }
    }

    private static func scheduleDailyDigest(
        transactions: [Transaction],
        currencyCode: String,
        center: UNUserNotificationCenter,
        now: Date,
        calendar: Calendar,
        quietHours: QuietHours
    ) async {
        let todayTransactions = transactions.filter { calendar.isDate($0.localDate(in: calendar), inSameDayAs: now) }
        guard !todayTransactions.isEmpty,
              let deliveryDate = NotificationPlanning.dailyDigestDate(
                now: now,
                calendar: calendar,
                quietHours: quietHours
              ) else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Dein Tagesüberblick")
        let countText = NotificationPlanning.bookingCount(todayTransactions.count)
        let expensesText = CurrencyTotals.text(of: todayTransactions, fallback: currencyCode) {
            NotificationPlanning.netExpenses($0)
        }
        content.body = String(localized: "Heute: \(countText), Ausgaben \(expensesText).")
        content.sound = .default
        content.threadIdentifier = "summary"
        content.categoryIdentifier = "summary"
        let identifier = dailyDigestIdentifier
        do {
            try await center.add(
                UNNotificationRequest(
                    identifier: identifier,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(
                        dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: deliveryDate),
                        repeats: false
                    )
                )
            )
        } catch {
            AppLogger.persistence.error(
                "Tagesüberblick konnte nicht geplant werden: \(error)"
            )
        }
    }

    /// Now, or at the end of the quiet hours.
    private static func immediateTrigger(
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> UNNotificationTrigger {
        let deliveryDate = QuietHours.stored().deliveryDate(for: now, calendar: calendar)
        guard deliveryDate > now else {
            return UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        }
        return UNCalendarNotificationTrigger(
            dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: deliveryDate),
            repeats: false
        )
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

    /// Calendar day of a date as part of a notification identifier. Plain
    /// components on purpose: pending identifiers must stay as they are.
    static func dayKey(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }
}

private extension Transaction {
    var absoluteNotificationAmount: Decimal {
        amount < 0 ? -amount : amount
    }
}

/// Pieces of work one after the other, in the order they came in.
final class SerialRuns {
    private var last: Task<Void, Never>?

    func enqueue(_ work: @escaping () async -> Void) {
        let previous = last
        last = Task {
            await previous?.value
            await work()
        }
    }
}
