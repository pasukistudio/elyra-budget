import Foundation
import SwiftData

/// A top-level financial area such as a personal or shared account.
@Model
final class BudgetGroup {
    var id: UUID = UUID()
    var name: String = ""
    var iconName: String = "person.2.fill"
    var iconColorHex: String = "#007AFF"
    var sortOrder: Int = 0
    var isArchived: Bool = false
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    /// The currency everything in this area is kept in, as an ISO code. It is
    /// never converted. Stored as text so a code a later version adds is kept
    /// as it is.
    var currencyRawValue: String = AppCurrency.eur.rawValue

    /// The fallback monthly allowance used when a month has no override.
    /// A value of `0` means that no group allowance has been configured yet.
    var standardMonthlyBudget: Decimal = 0
    /// Upper utilization percentage for the green budget status.
    var greenBudgetThreshold: Int = 70
    /// Upper utilization percentage for the orange budget status.
    var orangeBudgetThreshold: Int = 100
    /// Rounds expense transactions up to the next full currency unit.
    var roundUpTransactionsEnabled: Bool = false
    /// Identifies the automatically created reserve that receives round-up differences.
    var roundUpReserveID: UUID?

    @Relationship(
        deleteRule: .cascade,
        inverse: \BudgetGroupMonthlyAllocation.group
    )
    var monthlyAllocations: [BudgetGroupMonthlyAllocation]? = []

    @Relationship(
        deleteRule: .nullify,
        inverse: \Budget.group
    )
    var budgets: [Budget]? = []

    @Relationship(
        deleteRule: .nullify,
        inverse: \FixedCost.group
    )
    var fixedCosts: [FixedCost]? = []

    @Relationship(
        deleteRule: .nullify,
        inverse: \SavingsGoal.group
    )
    var savingsGoals: [SavingsGoal]? = []

    @Relationship(
        deleteRule: .nullify,
        inverse: \Transaction.group
    )
    var transactions: [Transaction]? = []

    init(
        name: String = "",
        iconName: String = "person.2.fill",
        iconColorHex: String = "#007AFF",
        sortOrder: Int = 0,
        standardMonthlyBudget: Decimal = 0,
        greenBudgetThreshold: Int = 70,
        orangeBudgetThreshold: Int = 100,
        currencyRawValue: String = AppCurrency.eur.rawValue
    ) {
        self.id = UUID()
        self.currencyRawValue = currencyRawValue
        self.name = name
        self.iconName = iconName
        self.iconColorHex = iconColorHex
        self.sortOrder = sortOrder
        self.standardMonthlyBudget = standardMonthlyBudget
        self.greenBudgetThreshold = greenBudgetThreshold
        self.orangeBudgetThreshold = orangeBudgetThreshold
        self.roundUpTransactionsEnabled = false
        self.roundUpReserveID = nil
        self.createdAt = .now
        self.updatedAt = .now
    }

    /// The currency if this app knows it; the euro otherwise.
    var currency: AppCurrency {
        AppCurrency.resolved(currencyRawValue)
    }

    /// Whether anything in the area has an amount. From then on its currency
    /// stays: a new one would only change the symbol of the amounts.
    var hasCurrencyContent: Bool {
        !(transactions ?? []).isEmpty
            || !(fixedCosts ?? []).isEmpty
            || !(savingsGoals ?? []).isEmpty
            || (budgets ?? []).contains { $0.limit != 0 }
            || (monthlyAllocations ?? []).contains { $0.amount != 0 }
            || standardMonthlyBudget != 0
    }

    /// Whether the name is one of the personal area's. For the area itself use
    /// `isPersonal(among:)`: an area called "Personal" may also be an ordinary
    /// one made in an earlier version.
    var hasPersonalName: Bool {
        Self.isPersonalName(name)
    }

    /// The name is stored as created, in the language of the device at that
    /// time, so both spellings count — on every device, whatever its language.
    static let personalNames = ["Persönlich", "Personal"]

    static func isPersonalName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return personalNames.contains { trimmed.localizedCaseInsensitiveCompare($0) == .orderedSame }
    }

    /// The areas for oneself. "Persönlich" is the one the app makes; "Personal"
    /// only counts where the device has no "Persönlich", because a person's own
    /// area is never called both. An ordinary area an earlier version let be
    /// called "Personal" stays an ordinary one next to the real personal area.
    static func personalAreas(in all: [BudgetGroup]) -> [BudgetGroup] {
        let named = all.filter(\.hasPersonalName)
        let german = named.filter {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .localizedCaseInsensitiveCompare(personalNames[0]) == .orderedSame
        }
        return german.isEmpty ? named : german
    }

    /// The area for oneself. It is not offered for sharing.
    func isPersonal(among all: [BudgetGroup]) -> Bool {
        Self.personalAreas(in: all).contains { $0 === self }
    }

    /// The personal area keeps its name. If there are two of them, one has to
    /// be renamable.
    static func keepsName(_ group: BudgetGroup?, among all: [BudgetGroup]) -> Bool {
        guard let group, group.isPersonal(among: all) else { return false }
        return personalAreas(in: all).allSatisfy { $0 === group }
    }

    /// Only one area can be the personal one. An area that already has the
    /// name keeps it.
    static func isNameTaken(_ name: String, for group: BudgetGroup?, among all: [BudgetGroup]) -> Bool {
        guard isPersonalName(name), group?.isPersonal(among: all) != true else { return false }
        if let group, group.name.trimmingCharacters(in: .whitespacesAndNewlines)
            == name.trimmingCharacters(in: .whitespacesAndNewlines) {
            return false
        }
        return !personalAreas(in: all.filter { $0 !== group }).isEmpty
    }

    func monthlyBudget(for month: Date, calendar: Calendar = .autoupdatingCurrent) -> Decimal {
        let monthStart = calendar.dateInterval(of: .month, for: month)?.start ?? month
        if let override = (monthlyAllocations ?? []).first(where: {
            calendar.isDate($0.monthStart, equalTo: monthStart, toGranularity: .month)
        }) {
            return override.amount
        }
        return standardMonthlyBudget
    }

    func monthlyAllocation(for month: Date, calendar: Calendar = .autoupdatingCurrent) -> BudgetGroupMonthlyAllocation? {
        let monthStart = calendar.dateInterval(of: .month, for: month)?.start ?? month
        return (monthlyAllocations ?? []).first {
            calendar.isDate($0.monthStart, equalTo: monthStart, toGranularity: .month)
        }
    }
}

/// A month-specific override for a budget group's monthly allowance.
@Model
final class BudgetGroupMonthlyAllocation {
    var monthStart: Date = Date()
    var amount: Decimal = 0
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var group: BudgetGroup?

    /// `monthStart` is any date in the month, read in the device's calendar.
    /// It is kept at noon UTC on the first, see
    /// `SwiftDataBudgetGroupRepository.storedMonthStart(for:)`.
    init(monthStart: Date, amount: Decimal, group: BudgetGroup? = nil) {
        self.monthStart = AllocationMonthKey.canonicalMonthStart(
            for: AllocationMonthKey.monthKey(for: monthStart, calendar: .autoupdatingCurrent)
        ) ?? monthStart
        self.amount = amount
        self.group = group
        self.createdAt = .now
        self.updatedAt = .now
    }
}
