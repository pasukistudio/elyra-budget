import Foundation
import SwiftData

@Model
final class Budget {
    // MARK: - Grunddaten

    var id: UUID = UUID()

    var name: String = ""

    // MARK: - Darstellung

    var iconName: String = "cart.fill"
    var iconColorHex: String = "#FF9500"

    // MARK: - Budgeteinstellungen

    /// `0` bedeutet: Das Budget besitzt kein Limit.
    var limit: Decimal = 0

    var includesFixedCosts: Bool = true

    /// Optional until budget groups are introduced for existing data.
    var group: BudgetGroup?

    // MARK: - Buchungen

    @Relationship(
        deleteRule: .nullify,
        inverse: \Transaction.budget
    )
    var transactions: [Transaction]? = []

    @Relationship(
        deleteRule: .nullify,
        inverse: \FixedCost.budget
    )
    var fixedCosts: [FixedCost]? = []

    @Relationship(
        deleteRule: .nullify,
        inverse: \SavingsGoal.budget
    )
    var savingsGoals: [SavingsGoal]? = []

    /// The limits of earlier months, see `BudgetLimits`. Empty while the limit
    /// has never changed since this is recorded: then `limit` goes for all.
    var limitHistory: String = ""

    // MARK: - Organisation

    var sortOrder: Int = 0
    var isArchived: Bool = false
    /// When it was archived. `nil` for active budgets, and for budgets that
    /// were archived before this was recorded.
    var archivedAt: Date?
    /// Gaps between ending and restarting the budget, see `BudgetPauses`.
    /// Empty for a budget that never came back.
    var pausedPeriods: String = ""
    /// Deleted by the person: gone from the archive and from offers to restore,
    /// but kept while bookings or plans still point to it, so earlier months
    /// show it as they did.
    var isHidden: Bool = false

    // MARK: - Zeitstempel

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    // MARK: - Initialisierung

    init(
        name: String = "",
        iconName: String = "cart.fill",
        iconColorHex: String = "#FF9500",
        limit: Decimal = 0,
        includesFixedCosts: Bool = true,
        group: BudgetGroup? = nil,
        sortOrder: Int = 0,
        isArchived: Bool = false
    ) {
        self.id = UUID()
        self.name = name
        self.iconName = iconName
        self.iconColorHex = iconColorHex
        self.limit = limit
        self.includesFixedCosts = includesFixedCosts
        self.group = group
        self.sortOrder = sortOrder
        self.isArchived = isArchived
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    // MARK: - Berechnete Budgetwerte

    func transactions(in month: Date, calendar: Calendar = .autoupdatingCurrent) -> [Transaction] {
        return (transactions ?? []).filter {
            $0.isInMonth(of: month, calendar: calendar)
        }
    }

    func spentAmount(in month: Date, calendar: Calendar = .autoupdatingCurrent) -> Decimal {
        transactions(in: month, calendar: calendar).reduce(.zero) {
            $0 + budgetImpact(for: $1)
        }
    }

    /// Returns the portion of a transaction that consumes this budget. Fixed
    /// costs can be displayed in the transaction history without consuming a
    /// budget when the user disables "Fixkosten anrechnen" for that budget.
    func budgetImpact(for transaction: Transaction) -> Decimal {
        guard includesFixedCosts || transaction.fixedCostID == nil else {
            return 0
        }
        return transaction.budgetImpact
    }

    /// Whether the limit belongs to a month when the area has no monthly
    /// budget of its own and the budgets add up instead. Ending a budget must
    /// not change the past: it counts up to the month it ended in, in months
    /// with its bookings, and again from the month it was restarted in. A
    /// budget ended without a booking in the current month counts only up to
    /// the month before (`archivedAt` is then the end of that month). Without
    /// an archive date the last change stands in for it. A new budget counts
    /// from the month it was made in.
    func countsTowardsLimit(in month: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        guard let monthInterval = calendar.dateInterval(of: .month, for: month) else { return false }
        if (transactions ?? []).contains(where: { $0.isInMonth(of: month, calendar: calendar) }) { return true }
        if BudgetPauses.contains(monthStart: monthInterval.start, in: pausedPeriods, calendar: calendar) { return false }
        if !BudgetLimits.exists(in: month, history: limitHistory, calendar: calendar) { return false }
        guard isArchived else { return true }
        return monthInterval.start <= (archivedAt ?? updatedAt)
    }

    /// The limit a month had. The running month and later ones have the
    /// current limit; before a budget was made it had none.
    func limit(in month: Date, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Decimal {
        BudgetLimits.limit(in: month, history: limitHistory, current: limit, now: now, calendar: calendar)
    }

    /// Changes the limit from the month of `date` on. Earlier months keep theirs.
    func changeLimit(to new: Decimal, on date: Date = .now, calendar: Calendar = .autoupdatingCurrent) {
        guard new != limit else { return }
        limitHistory = BudgetLimits.recording(
            new, instead: limit, month: BudgetLimits.monthNumber(date, calendar), in: limitHistory
        )
        limit = new
    }

    /// Fixes the end date of a budget ended before it was recorded, so a later
    /// change (which moves `updatedAt`) cannot move the end with it.
    func pinArchiveDate() {
        if isArchived, archivedAt == nil { archivedAt = updatedAt }
    }

    /// The budgets of the chosen area, all of them without one.
    static func inArea(_ group: BudgetGroup?, of budgets: [Budget]) -> [Budget] {
        guard let group else { return budgets }
        return budgets.filter { $0.group === group }
    }

    /// Automatic bookings must not bring an ended budget back: they book
    /// without a budget instead.
    var ifActive: Budget? { isArchived ? nil : self }

    /// Whether the budget was ever used: bookings, fixed costs or savings
    /// goals point to it. Only an unused budget may be deleted for good.
    var isUsed: Bool {
        !(transactions ?? []).isEmpty || !(fixedCosts ?? []).isEmpty || !(savingsGoals ?? []).isEmpty
    }
}

/// The months a budget did not count between ending and restarting it, kept
/// as `from:until;from:until` with month numbers (Gregorian year * 12 + month
/// - 1), so devices in other time zones and calendars agree. A month is in a gap from `from` up to
/// but not including `until`. A budget can come back several times.
enum BudgetPauses {
    static func monthNumber(of date: Date, calendar: Calendar = .autoupdatingCurrent) -> Int {
        number(of: date, in: OccurrenceDay.gregorian(calendar))
    }

    private static func number(of date: Date, in calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return (parts.year ?? 0) * 12 + (parts.month ?? 1) - 1
    }

    static func contains(monthStart: Date, in stored: String, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        let month = monthNumber(of: monthStart, calendar: calendar)
        // Earlier versions counted in the device's calendar, see
        // `SkippedOccurrences`.
        let numbers = [month, month + 543 * 12, number(of: monthStart, in: calendar)]
        return periods(in: stored).contains { period in
            numbers.contains { $0 >= period.from && $0 < period.until }
        }
    }

    static func adding(from: Int, until: Int, to stored: String) -> String {
        guard from < until else { return stored }
        return (periods(in: stored) + [(from, until)]).map { "\($0.from):\($0.until)" }.joined(separator: ";")
    }

    static func periods(in stored: String) -> [(from: Int, until: Int)] {
        stored.split(separator: ";").compactMap { part in
            let bounds = part.split(separator: ":").compactMap { Int($0) }
            return bounds.count == 2 ? (bounds[0], bounds[1]) : nil
        }
    }
}
