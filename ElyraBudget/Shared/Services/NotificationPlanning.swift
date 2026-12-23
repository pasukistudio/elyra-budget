import Foundation
import UserNotifications

/// A budget that crossed one of its warning thresholds and has not been told yet.
struct BudgetWarning: Equatable {
    let budgetName: String
    /// The highest threshold reached. Lower ones crossed at the same time are
    /// not announced on their own.
    let threshold: Int
    /// Remembers that this warning was sent.
    let key: String
    /// Every threshold this warning stands for, `key` included.
    var coveredKeys: [String] = []
}

/// Hours in which nothing should ring. A notification due in them waits for
/// their end.
nonisolated struct QuietHours: Equatable {
    var isEnabled = true
    var start = 22
    var end = 7

    static let off = QuietHours(isEnabled: false)

    private static let enabledKey = "elyraBudget.notifications.quiet.enabled"
    private static let startKey = "elyraBudget.notifications.quiet.start"
    private static let endKey = "elyraBudget.notifications.quiet.end"

    func contains(hour: Int) -> Bool {
        guard isEnabled, start != end else { return false }
        return start > end
            ? hour >= start || hour < end
            : hour >= start && hour < end
    }

    /// When a notification due at `date` may be shown: unchanged outside the
    /// quiet hours, otherwise at their end.
    func deliveryDate(for date: Date, calendar: Calendar) -> Date {
        guard contains(hour: calendar.component(.hour, from: date)),
              let endOfQuiet = calendar.date(bySettingHour: end, minute: 0, second: 0, of: date) else {
            return date
        }
        return endOfQuiet > date
            ? endOfQuiet
            : calendar.date(byAdding: .day, value: 1, to: endOfQuiet) ?? endOfQuiet
    }

    /// Kept for the schedulers that run without the profile at hand.
    func store(in defaults: UserDefaults = .standard) {
        defaults.set(isEnabled, forKey: Self.enabledKey)
        defaults.set(start, forKey: Self.startKey)
        defaults.set(end, forKey: Self.endKey)
    }

    static func stored(in defaults: UserDefaults = .standard) -> QuietHours {
        var result = QuietHours()
        if let enabled = defaults.object(forKey: enabledKey) as? Bool { result.isEnabled = enabled }
        if let start = defaults.object(forKey: startKey) as? Int { result.start = start }
        if let end = defaults.object(forKey: endKey) as? Int { result.end = end }
        return result
    }
}

/// The notification switches. Without a profile the values of a new profile
/// apply, not "everything on".
struct NotificationPreferences: Equatable {
    var budget: Bool
    var savingsContributions: Bool
    var goalCompleted: Bool
    var bookingFailures: Bool
    var monthlySummary: Bool
    var forecastRisks: Bool
    var overdueFixedCosts: Bool
    var unusualExpenses: Bool
    var dailyDigest: Bool
    var quietHours: QuietHours
    var greenThreshold: Int
    var orangeThreshold: Int
    var currencyCode: String

    private static let newProfile = UserSettings()

    init(settings: UserSettings?) {
        let source = settings ?? Self.newProfile
        budget = source.budgetNotificationsEnabled
        savingsContributions = source.savingsContributionNotificationsEnabled
        goalCompleted = source.savingsGoalCompletionNotificationsEnabled
        bookingFailures = source.automaticBookingFailureNotificationsEnabled
        monthlySummary = source.monthlySummaryNotificationsEnabled
        forecastRisks = source.forecastRiskNotificationsEnabled
        overdueFixedCosts = source.overdueFixedCostNotificationsEnabled
        unusualExpenses = source.unusualExpenseNotificationsEnabled
        dailyDigest = source.dailyDigestNotificationsEnabled
        quietHours = QuietHours(
            isEnabled: source.notificationQuietHoursEnabled,
            start: source.notificationQuietHoursStart,
            end: source.notificationQuietHoursEnd
        )
        greenThreshold = source.greenBudgetThreshold
        orangeThreshold = source.orangeBudgetThreshold
        currencyCode = source.currencyRawValue
    }

    /// Saving a budget with a limit is a moment to ask: its warning needs the
    /// permission. The switch is on from the start, so nobody else would.
    func asksAfterSavingBudget(limit: Decimal, status: UNAuthorizationStatus) -> Bool {
        budget && limit > 0 && status == .notDetermined
    }
}

/// The rules behind the local notifications, kept apart from the system
/// calls so they can be tested.
enum NotificationPlanning {
    /// iOS keeps this many scheduled notifications and drops the rest.
    static let systemLimit = 64
    /// Room kept free for the monthly reminder, the daily digest and
    /// notifications that wait for the end of the quiet hours.
    static let reservedSlots = 8
    static let savingsPrefix = "savings-contribution-"

    /// What reminders for fixed costs and savings contributions may use together.
    static var reminderCapacity: Int { systemLimit - reservedSlots }

    /// Splits `capacity` between two lists of due dates so that the soonest
    /// reminders of both are kept and later ones make room. Both lists must be
    /// sorted by date.
    static func allocate(
        fixedCosts: [Date],
        savings: [Date],
        capacity: Int
    ) -> (fixedCosts: Int, savings: Int) {
        var fixed = 0
        var saved = 0
        while fixed + saved < max(capacity, 0) {
            let nextFixed = fixed < fixedCosts.count ? fixedCosts[fixed] : nil
            let nextSaved = saved < savings.count ? savings[saved] : nil
            switch (nextFixed, nextSaved) {
            case (nil, nil): return (fixed, saved)
            case (.some, nil): fixed += 1
            case (nil, .some): saved += 1
            case let (.some(a), .some(b)):
                if a <= b { fixed += 1 } else { saved += 1 }
            }
        }
        return (fixed, saved)
    }

    // MARK: - Budget warnings

    /// One warning per budget, threshold and month.
    static func budgetWarningKey(budget: UUID, threshold: Int, now: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: now)
        return "elyraBudget.notification.budget.\(budget.uuidString).\(parts.year ?? 0)-\(parts.month ?? 0).\(threshold)"
    }

    /// Until version 1.6 the key held the name and the day, so a warning came
    /// every day. A warning already sent this month under that key counts.
    private static func legacyKeys(name: String, threshold: Int, now: Date, calendar: Calendar) -> [String] {
        guard let days = calendar.range(of: .day, in: .month, for: now) else { return [] }
        let parts = calendar.dateComponents([.year, .month], from: now)
        return days.map {
            "elyraBudget.notification.budget.\(name).\(parts.year ?? 0)-\(parts.month ?? 0)-\($0).\(threshold)"
        }
    }

    static func dueBudgetWarnings(
        budgets: [Budget],
        transactions: [Transaction],
        defaultThresholds: (green: Int, orange: Int),
        now: Date,
        calendar: Calendar,
        defaults: UserDefaults = .standard
    ) -> [BudgetWarning] {
        var result: [BudgetWarning] = []
        for budget in budgets where !budget.isArchived && budget.limit > 0 {
            var thresholds: [Int] = []
            for value in [
                budget.group?.greenBudgetThreshold ?? defaultThresholds.green,
                budget.group?.orangeBudgetThreshold ?? defaultThresholds.orange
            ] where value > 0 && !thresholds.contains(value) {
                thresholds.append(value)
            }
            thresholds.sort()
            let spent = transactions
                .filter { $0.budget === budget && $0.isInMonth(of: now, calendar: calendar) }
                .reduce(Decimal.zero) { $0 + budget.budgetImpact(for: $1) }

            // Crossing two thresholds at once gives one warning, the higher one.
            var crossed: [(threshold: Int, key: String)] = []
            for threshold in thresholds where spent * 100 >= Decimal(threshold) * budget.limit {
                let key = budgetWarningKey(budget: budget.id, threshold: threshold, now: now, calendar: calendar)
                let sentBefore = defaults.bool(forKey: key)
                    || legacyKeys(name: budget.name, threshold: threshold, now: now, calendar: calendar)
                        .contains { defaults.bool(forKey: $0) }
                guard !sentBefore else { continue }
                crossed.append((threshold, key))
            }
            if let highest = crossed.last {
                result.append(BudgetWarning(
                    budgetName: budget.name,
                    threshold: highest.threshold,
                    key: highest.key,
                    coveredKeys: crossed.map(\.key)
                ))
            }
        }
        return result
    }

    // MARK: - Savings contributions

    /// The automatic contributions still to come within a year, soonest first,
    /// with the moment of their reminder. Skipped dates, booked ones and those
    /// after the goal is reached are left out.
    static func savingsReminders(
        goals: [SavingsGoal],
        transactions: [Transaction],
        now: Date,
        calendar: Calendar,
        quietHours: QuietHours = .off,
        reminderHour: Int = 9
    ) -> [(goal: SavingsGoal, occurrence: Date, reminder: Date)] {
        let booked = Set(
            transactions.compactMap { transaction -> String? in
                guard let goalID = transaction.savingsGoalID,
                      let date = transaction.savingsGoalOccurrenceDate else { return nil }
                return SavingsGoalScheduler.marker(for: goalID, date: date, calendar: calendar)
            }
        )
        let horizon = calendar.date(byAdding: .year, value: 1, to: now) ?? now
        var result: [(goal: SavingsGoal, occurrence: Date, reminder: Date)] = []

        for goal in goals where !goal.isArchived && goal.automaticBooking && goal.contributionAmount > 0 {
            // Like the booking itself: once the target is reached nothing more
            // is booked, the last installment covers what is left.
            var remaining: Decimal?
            if goal.type == .goal, let target = goal.targetAmount, target > 0 {
                remaining = target - goal.savedAmount
            }
            let open = goal.openOccurrenceDates(through: horizon, asOf: now, calendar: calendar) {
                booked.contains(SavingsGoalScheduler.marker(for: goal.id, date: $0, calendar: calendar))
            }
            for occurrence in open {
                if let left = remaining {
                    guard left > 0 else { break }
                    remaining = left - goal.contributionAmount
                }
                guard let due = calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: occurrence) else {
                    continue
                }
                // Waiting for the end of the quiet hours it is still to come.
                let delivery = quietHours.deliveryDate(for: due, calendar: calendar)
                guard delivery > now else { continue }
                result.append((goal, occurrence, delivery))
            }
        }
        return result.sorted { $0.reminder < $1.reminder }
    }

    // MARK: - Summaries

    /// The bookings of `interval`. Unlike `DateInterval.contains` without its
    /// end: midnight of the 1st belongs to the new month only.
    static func transactions(
        _ transactions: [Transaction],
        in interval: DateInterval,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [Transaction] {
        transactions.filter {
            let date = $0.localDate(in: calendar)
            return date >= interval.start && date < interval.end
        }
    }

    /// Spending minus refunds, as the overview counts it.
    static func netExpenses(_ transactions: [Transaction]) -> Decimal {
        let spent = transactions
            .filter { $0.type == .expense }
            .reduce(Decimal.zero) { $0 + $1.notificationMagnitude }
        let refunded = transactions
            .filter { $0.type == .refund }
            .reduce(Decimal.zero) { $0 + $1.notificationMagnitude }
        return max(spent - refunded, 0)
    }

    /// The daily digest comes at six in the evening. Later in the day there
    /// is none: one planned for tomorrow would show today's numbers.
    static func dailyDigestDate(
        now: Date,
        calendar: Calendar,
        quietHours: QuietHours = .off,
        hour: Int = 18
    ) -> Date? {
        guard let today = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) else { return nil }
        let delivery = quietHours.deliveryDate(for: today, calendar: calendar)
        guard delivery > now, calendar.isDate(delivery, inSameDayAs: now) else { return nil }
        return delivery
    }

    // MARK: - Unusual expenses

    /// Expenses of this month that stand out against the last six months:
    /// at least twice the average and above nine in ten earlier expenses.
    /// Without ten earlier expenses nothing is usual yet. Each currency is
    /// compared with itself only. Only bookings entered in the last three
    /// days count, so switching the notice on does not report the whole month
    /// at once.
    static func unusualExpenses(
        transactions: [Transaction],
        now: Date,
        calendar: Calendar,
        fallbackCurrency: String = AppCurrency.regionDefault().rawValue
    ) -> [Transaction] {
        guard let month = calendar.dateInterval(of: .month, for: now),
              let historyStart = calendar.date(byAdding: .month, value: -6, to: month.start) else {
            return []
        }
        let variable = transactions.filter {
            $0.type == .expense && $0.fixedCostID == nil && $0.savingsGoalID == nil
        }
        let recent = calendar.date(byAdding: .day, value: -3, to: now) ?? now

        return CurrencyTotals.grouped(variable, fallback: fallbackCurrency).flatMap { group -> [Transaction] in
            let history = group.transactions
                .filter { $0.date >= historyStart && $0.date < month.start }
                .map(\.notificationMagnitude)
                .sorted()
            guard history.count >= 10 else { return [] }
            let average = history.reduce(Decimal.zero, +) / Decimal(history.count)
            let percentile = history[min(Int(Double(history.count) * 0.9), history.count - 1)]
            let threshold = max(average * 2, percentile)

            return Self.transactions(group.transactions, in: month, calendar: calendar).filter {
                $0.createdAt >= recent
                    && $0.notificationMagnitude > threshold
            }
        }
    }

    // MARK: - Texts

    /// "A", "A und B", "A, B und C" (in English "A, B, and C").
    static func listed(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        guard names.count > 1 else { return last }
        // In the language of the app, not of the region setting.
        let formatter = ListFormatter()
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "de")
        return formatter.string(from: names) ?? last
    }

    /// An amount as the app shows it elsewhere, for example "12,50 €".
    static func formatted(
        _ amount: Decimal,
        currencyCode: String,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        amount.formatted(.currency(code: currencyCode).locale(locale))
    }

    static func bookingCount(_ count: Int) -> String {
        String(localized: "\(count) Buchungen")
    }
}

private extension Transaction {
    var notificationMagnitude: Decimal {
        amount < 0 ? -amount : amount
    }
}
