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

    // MARK: - Organisation

    var sortOrder: Int = 0
    var isArchived: Bool = false
    /// When it was archived. `nil` for active budgets, and for budgets that
    /// were archived before this was recorded.
    var archivedAt: Date?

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

    func transactions(in month: Date, calendar: Calendar = .current) -> [Transaction] {
        return (transactions ?? []).filter {
            $0.date.isInSameMonth(as: month, calendar: calendar)
        }
    }

    func spentAmount(in month: Date, calendar: Calendar = .current) -> Decimal {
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
    /// budget of its own and the budgets add up instead. An archived
    /// budget still counts up to the month it was archived in and in months
    /// with its bookings, so archiving does not change the status of the
    /// past while its spending still counts there. Without an archive date
    /// the last change stands in for it.
    func countsTowardsLimit(in month: Date, calendar: Calendar = .current) -> Bool {
        guard isArchived else { return true }
        guard let monthInterval = calendar.dateInterval(of: .month, for: month) else { return false }
        if monthInterval.start <= (archivedAt ?? updatedAt) { return true }
        return (transactions ?? []).contains { monthInterval.contains($0.date) }
    }
}
