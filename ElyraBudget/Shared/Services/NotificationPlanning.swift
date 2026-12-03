import Foundation

/// A budget that crossed one of its warning thresholds and has not been told yet.
struct BudgetWarning: Equatable {
    let budgetName: String
    let threshold: Int
    /// Remembers that this warning was sent.
    let key: String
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
                .filter { $0.budget === budget && $0.date.isInSameMonth(as: now, calendar: calendar) }
                .reduce(Decimal.zero) { $0 + budget.budgetImpact(for: $1) }
            let progress = NSDecimalNumber(decimal: spent / budget.limit).doubleValue * 100

            for threshold in thresholds where progress >= Double(threshold) {
                let key = budgetWarningKey(budget: budget.id, threshold: threshold, now: now, calendar: calendar)
                let sentBefore = defaults.bool(forKey: key)
                    || legacyKeys(name: budget.name, threshold: threshold, now: now, calendar: calendar)
                        .contains { defaults.bool(forKey: $0) }
                guard !sentBefore else { continue }
                result.append(BudgetWarning(budgetName: budget.name, threshold: threshold, key: key))
            }
        }
        return result
    }

    // MARK: - Texts

    /// An amount as the app shows it elsewhere, for example "12,50 €".
    static func formatted(
        _ amount: Decimal,
        currencyCode: String,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        amount.formatted(.currency(code: currencyCode).locale(locale))
    }

    static func bookingCount(_ count: Int) -> String {
        count == 1 ? "1 Buchung" : "\(count) Buchungen"
    }
}
