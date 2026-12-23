import Foundation
import SwiftData

/// Translates between SwiftData models and server rows. Device timestamps are
/// not synced; receipt files travel separately, see `SyncReceipt`.
@MainActor
struct SyncMapping {
    let context: ModelContext

    private typealias F = SyncFormat

    /// Allocations have no ID of their own; two devices must derive the same.
    static func allocationID(household: UUID, month: Date, calendar: Calendar = .autoupdatingCurrent) -> UUID {
        let parts = SyncFormat.gregorian(calendar).dateComponents([.year, .month], from: month)
        return DeterministicID.uuid(
            for: "allocation|\(SyncFormat.key(household))|\(parts.year ?? 0)-\(parts.month ?? 0)"
        )
    }

    static let archiveDateColumn = "archived_at"
    static let pausedPeriodsColumn = "paused_periods"
    static let hiddenColumn = "is_hidden"
    /// Not part of the rows of an area: see `syncAreaCurrencies`.
    static let currencyColumn = "currency"

    // MARK: - Reading

    func groups() throws -> [BudgetGroup] {
        try context.fetch(FetchDescriptor<BudgetGroup>())
    }

    /// Every row of one household, by table and row key.
    func rows(for group: BudgetGroup) -> [SyncTable: [String: SyncRow]] {
        let household = group.id
        var result: [SyncTable: [String: SyncRow]] = [:]
        func add(_ table: SyncTable, _ id: UUID, _ row: SyncRow) {
            var row = row
            row["id"] = F.value(id)
            if table != .households { row["household_id"] = F.value(household) }
            result[table, default: [:]][F.key(id)] = row
        }

        add(.households, household, [
            "name": .string(group.name),
            "icon_name": .string(group.iconName),
            "icon_color_hex": .string(group.iconColorHex),
            // Sorting and archiving an area is a choice of each member, not of
            // the area, so neither column is sent. They travel per member, see
            // `AreaPref`; the columns here stay for older apps.
            "standard_monthly_budget": .number(group.standardMonthlyBudget),
            "green_budget_threshold": .int(group.greenBudgetThreshold),
            "orange_budget_threshold": .int(group.orangeBudgetThreshold),
            "round_up_enabled": .bool(group.roundUpTransactionsEnabled),
            "round_up_reserve_id": F.value(group.roundUpReserveID)
        ])

        let budgetIDs = Set((group.budgets ?? []).map(\.id))
        // A savings goal can only point to a fixed cost, not to a plan.
        let fixedCostIDs = Set((group.fixedCosts ?? []).filter { !$0.isInstallment }.map(\.id))
        /// A reference into another household would be rejected by the server.
        func budgetRef(_ budget: Budget?) -> SyncValue {
            F.value(budget.map(\.id).flatMap { budgetIDs.contains($0) ? $0 : nil })
        }

        for budget in group.budgets ?? [] {
            var row: SyncRow = [
                "name": .string(budget.name),
                "icon_name": .string(budget.iconName),
                "icon_color_hex": .string(budget.iconColorHex),
                "spending_limit": .number(budget.limit),
                "includes_fixed_costs": .bool(budget.includesFixedCosts),
                "sort_order": .int(budget.sortOrder),
                "is_archived": .bool(budget.isArchived),
                SyncMapping.pausedPeriodsColumn: .string(budget.pausedPeriods),
                SyncMapping.hiddenColumn: .bool(budget.isHidden)
            ]
            // Only sent when there is one, so a device that does not know the
            // date never empties it. The server clears it on restoring.
            if budget.isArchived, let archivedAt = budget.archivedAt {
                row[SyncMapping.archiveDateColumn] = F.timestamp(archivedAt)
            }
            add(.budgets, budget.id, row)
        }
        for cost in group.fixedCosts ?? [] {
            var row: SyncRow = [
                "budget_id": budgetRef(cost.budget),
                "title": .string(cost.title),
                "amount": .number(cost.amount),
                "frequency": .string(cost.frequencyRawValue),
                "schedule": .string(cost.scheduleRawValue),
                "anchor_date": F.day(cost.anchorDate),
                "configuration_effective_date": F.day(cost.configurationEffectiveDate),
                "day_of_month": .int(cost.dayOfMonth),
                "automatic_booking": .bool(cost.automaticBooking),
                "reminder_enabled": .bool(cost.reminderEnabled),
                "is_paused": .bool(cost.isPaused),
                "pause_until": F.day(cost.pauseUntil),
                "note": .string(cost.note),
                "skipped_occurrences": .string(cost.skippedOccurrences)
            ]
            if let total = cost.installmentTotal {
                row["total_amount"] = .number(total)
                row["paid_before_amount"] = .number(cost.installmentPaidBeforeAmount)
                row["paid_before_count"] = .int(cost.installmentPaidBeforeCount)
                add(.installmentPlans, cost.id, row)
            } else {
                add(.fixedCosts, cost.id, row)
            }
        }
        for goal in group.savingsGoals ?? [] {
            add(.savingsGoals, goal.id, [
                "budget_id": budgetRef(goal.budget),
                "fixed_cost_id": F.value(goal.fixedCost.map(\.id).flatMap { fixedCostIDs.contains($0) ? $0 : nil }),
                "name": .string(goal.name),
                "type": .string(goal.typeRawValue),
                "target_amount": F.value(goal.targetAmount),
                "target_date": F.day(goal.targetDate),
                "contribution_amount": .number(goal.contributionAmount),
                "frequency": .string(goal.frequencyRawValue),
                "schedule": .string(goal.scheduleRawValue),
                "anchor_date": F.day(goal.anchorDate),
                "day_of_month": .int(goal.dayOfMonth),
                "automatic_booking": .bool(goal.automaticBooking),
                "note": .string(goal.note),
                "icon_name": .string(goal.iconName),
                "icon_color_hex": .string(goal.iconColorHex),
                "sort_order": .int(goal.sortOrder),
                "is_archived": .bool(goal.isArchived),
                "skipped_occurrences": .string(goal.skippedOccurrences)
            ])
            for item in goal.contributions ?? [] {
                add(.contributions, item.id, [
                    "savings_goal_id": F.value(goal.id),
                    "amount": .number(item.amount),
                    "booked_at": F.timestamp(item.date),
                    "note": .string(item.note),
                    "automatic": .bool(item.automatic),
                    "occurrence_date": F.day(item.occurrenceDate),
                    "transaction_id": F.value(item.transactionID)
                ])
            }
        }
        for item in group.transactions ?? [] {
            var row: SyncRow = [
                "budget_id": budgetRef(item.budget),
                "title": .string(item.title),
                "amount": .number(item.amount),
                "booked_at": F.timestamp(item.date),
                "note": .string(item.note),
                "type": .string(item.typeRawValue),
                "fixed_cost_id": F.value(item.fixedCostID),
                "fixed_cost_occurrence_date": F.day(item.fixedCostOccurrenceDate),
                "fixed_cost_booking_automatic": F.value(item.fixedCostBookingAutomatic),
                "savings_goal_id": F.value(item.savingsGoalID),
                "savings_goal_covered_amount": F.value(item.savingsGoalCoveredAmount),
                "savings_goal_occurrence_date": F.day(item.savingsGoalOccurrenceDate),
                "savings_contribution_id": F.value(item.savingsContributionID),
                "round_up_original_amount": F.value(item.roundUpOriginalAmount),
                "round_up_contribution_id": F.value(item.roundUpSavingsContributionID)
            ]
            // Only the name is read here, not the file itself.
            if let filename = item.receiptFilename {
                row[SyncReceipt.column] = .string(
                    SyncReceipt.path(household: household, transaction: item.id, filename: filename)
                )
            }
            add(.transactions, item.id, row)
        }
        for allocation in group.monthlyAllocations ?? [] {
            add(.allocations, Self.allocationID(household: household, month: allocation.monthStart), [
                "month": F.monthStart(allocation.monthStart),
                "amount": .number(allocation.amount)
            ])
        }
        return result
    }

    // MARK: - Writing

    private func first<Model: PersistentModel>(_ descriptor: FetchDescriptor<Model>) throws -> Model? {
        try context.fetch(descriptor).first
    }

    private func group(_ id: UUID?) throws -> BudgetGroup? {
        guard let id else { return nil }
        return try first(FetchDescriptor<BudgetGroup>(predicate: #Predicate { $0.id == id }))
    }

    private func budget(_ id: UUID?) throws -> Budget? {
        guard let id else { return nil }
        return try first(FetchDescriptor<Budget>(predicate: #Predicate { $0.id == id }))
    }

    private func fixedCost(_ id: UUID?) throws -> FixedCost? {
        guard let id else { return nil }
        return try first(FetchDescriptor<FixedCost>(predicate: #Predicate { $0.id == id }))
    }

    private func goal(_ id: UUID?) throws -> SavingsGoal? {
        guard let id else { return nil }
        return try first(FetchDescriptor<SavingsGoal>(predicate: #Predicate { $0.id == id }))
    }

    private func transaction(_ id: UUID) throws -> Transaction? {
        try first(FetchDescriptor<Transaction>(predicate: #Predicate { $0.id == id }))
    }

    private func contribution(_ id: UUID) throws -> SavingsContribution? {
        try first(FetchDescriptor<SavingsContribution>(predicate: #Predicate { $0.id == id }))
    }

    func lastChange(ofBudget rowKey: String) throws -> Date? {
        try budget(UUID(uuidString: rowKey))?.updatedAt
    }

    /// The bytes to upload for a transaction's receipt.
    func receiptData(rowKey: String) throws -> Data? {
        guard let id = UUID(uuidString: rowKey), let item = try transaction(id) else { return nil }
        return item.receiptData ?? item.receiptFilename.flatMap(TransactionReceiptService.syncableData(for:))
    }

    /// Creates or updates the model for a server row.
    func apply(
        _ row: SyncRow,
        table: SyncTable,
        receipt: Data? = nil,
        receiptWasSynced: Bool = false
    ) throws {
        guard let id = row.uuid("id") else { return }
        let owner = try group(row.uuid("household_id"))
        if table != .households && owner == nil { return }

        switch table {
        case .households:
            let existing = try group(id)
            // A new area goes to the end of this device's own order.
            let nextOrder = existing == nil ? (try groups().map(\.sortOrder).max() ?? -1) + 1 : 0
            let value = existing ?? insert(BudgetGroup()) { $0.id = id }
            if existing == nil {
                value.sortOrder = nextOrder
                value.isArchived = false
            }
            value.name = row.string("name") ?? value.name
            value.iconName = row.string("icon_name") ?? value.iconName
            value.iconColorHex = row.string("icon_color_hex") ?? value.iconColorHex
            value.standardMonthlyBudget = row.decimal("standard_monthly_budget") ?? 0
            value.greenBudgetThreshold = row.int("green_budget_threshold") ?? 70
            value.orangeBudgetThreshold = row.int("orange_budget_threshold") ?? 100
            value.roundUpTransactionsEnabled = row.bool("round_up_enabled") ?? false
            value.roundUpReserveID = row.uuid("round_up_reserve_id")
        case .budgets:
            let existing = try budget(id)
            let value = existing ?? insert(Budget(name: "")) { $0.id = id }
            value.group = owner
            value.name = row.string("name") ?? ""
            value.iconName = row.string("icon_name") ?? value.iconName
            value.iconColorHex = row.string("icon_color_hex") ?? value.iconColorHex
            let limit = row.decimal("spending_limit") ?? 0
            if existing == nil {
                value.limit = limit
            } else {
                // Changed elsewhere: the months before keep the old one. The
                // server's own record is taken by `syncLimitHistories`.
                value.changeLimit(to: limit, on: min(F.date(fromTimestamp: row.string("updated_at")) ?? .now, .now))
            }
            value.includesFixedCosts = row.bool("includes_fixed_costs") ?? true
            value.sortOrder = row.int("sort_order") ?? 0
            value.isArchived = row.bool("is_archived") ?? false
            // Absent on a server without the column: keep what is here.
            if let paused = row.string(SyncMapping.pausedPeriodsColumn) { value.pausedPeriods = paused }
            if let hidden = row.bool(SyncMapping.hiddenColumn) { value.isHidden = hidden }
            if !value.isArchived {
                value.archivedAt = nil
            } else if let date = F.date(fromTimestamp: row.string(SyncMapping.archiveDateColumn)) {
                value.archivedAt = date
            }
        case .fixedCosts, .installmentPlans:
            let value = try fixedCost(id) ?? insert(FixedCost()) { $0.id = id }
            value.group = owner
            value.budget = try budget(row.uuid("budget_id"))
            value.title = row.string("title") ?? ""
            value.amount = row.decimal("amount") ?? 0
            value.frequencyRawValue = row.string("frequency") ?? value.frequencyRawValue
            value.scheduleRawValue = row.string("schedule") ?? value.scheduleRawValue
            value.anchorDate = F.date(fromDay: row.string("anchor_date")) ?? value.anchorDate
            value.configurationEffectiveDate = F.date(fromDay: row.string("configuration_effective_date"))
            value.dayOfMonth = row.int("day_of_month") ?? 1
            value.automaticBooking = row.bool("automatic_booking") ?? true
            value.reminderEnabled = row.bool("reminder_enabled") ?? true
            value.isPaused = row.bool("is_paused") ?? false
            value.pauseUntil = F.date(fromDay: row.string("pause_until"))
            value.note = row.string("note") ?? ""
            value.skippedOccurrences = row.string("skipped_occurrences") ?? ""
            if table == .installmentPlans {
                value.installmentTotal = row.decimal("total_amount") ?? 0
                value.installmentPaidBeforeAmount = row.decimal("paid_before_amount") ?? 0
                value.installmentPaidBeforeCount = row.int("paid_before_count") ?? 0
            }
        case .savingsGoals:
            let value = try goal(id) ?? insert(SavingsGoal()) { $0.id = id }
            value.group = owner
            value.budget = try budget(row.uuid("budget_id"))
            value.fixedCost = try fixedCost(row.uuid("fixed_cost_id"))
            value.name = row.string("name") ?? ""
            value.typeRawValue = row.string("type") ?? value.typeRawValue
            value.targetAmount = row.decimal("target_amount")
            value.targetDate = F.date(fromDay: row.string("target_date"))
            value.contributionAmount = row.decimal("contribution_amount") ?? 0
            value.frequencyRawValue = row.string("frequency") ?? value.frequencyRawValue
            value.scheduleRawValue = row.string("schedule") ?? value.scheduleRawValue
            value.anchorDate = F.date(fromDay: row.string("anchor_date")) ?? value.anchorDate
            value.dayOfMonth = row.int("day_of_month") ?? 1
            value.automaticBooking = row.bool("automatic_booking") ?? false
            value.note = row.string("note") ?? ""
            value.skippedOccurrences = row.string("skipped_occurrences") ?? ""
            value.iconName = row.string("icon_name") ?? value.iconName
            value.iconColorHex = row.string("icon_color_hex") ?? value.iconColorHex
            value.sortOrder = row.int("sort_order") ?? 0
            value.isArchived = row.bool("is_archived") ?? false
        case .transactions:
            let value = try transaction(id) ?? insert(Transaction()) { $0.id = id }
            value.group = owner
            value.budget = try budget(row.uuid("budget_id"))
            value.title = row.string("title") ?? ""
            value.amount = row.decimal("amount") ?? 0
            value.date = F.date(fromTimestamp: row.string("booked_at")) ?? value.date
            value.note = row.string("note") ?? ""
            value.typeRawValue = row.string("type") ?? value.typeRawValue
            value.fixedCostID = row.uuid("fixed_cost_id")
            value.fixedCostOccurrenceDate = F.date(fromDay: row.string("fixed_cost_occurrence_date"))
            value.fixedCostBookingAutomatic = row.bool("fixed_cost_booking_automatic")
            value.savingsGoalID = row.uuid("savings_goal_id")
            value.savingsGoalCoveredAmount = row.decimal("savings_goal_covered_amount")
            value.savingsGoalOccurrenceDate = F.date(fromDay: row.string("savings_goal_occurrence_date"))
            value.savingsContributionID = row.uuid("savings_contribution_id")
            value.roundUpOriginalAmount = row.decimal("round_up_original_amount")
            value.roundUpSavingsContributionID = row.uuid("round_up_contribution_id")
            if let path = row.string(SyncReceipt.column) {
                if let receipt, let filename = SyncReceipt.filename(fromPath: path) {
                    value.receiptFilename = filename
                    value.receiptData = receipt
                }
            } else if row[SyncReceipt.column] == .null && receiptWasSynced {
                // Removed on another device. One that was never uploaded stays.
                value.receiptFilename = nil
                value.receiptData = nil
                value.receiptRecordName = nil
            }
        case .contributions:
            guard let goal = try goal(row.uuid("savings_goal_id")) else { return }
            let value = try contribution(id) ?? insert(SavingsContribution(amount: 0)) { $0.id = id }
            value.goal = goal
            value.amount = row.decimal("amount") ?? 0
            value.date = F.date(fromTimestamp: row.string("booked_at")) ?? value.date
            value.note = row.string("note") ?? ""
            value.automatic = row.bool("automatic") ?? false
            value.occurrenceDate = F.date(fromDay: row.string("occurrence_date"))
            value.transactionID = row.uuid("transaction_id")
        case .allocations:
            guard let owner, let month = F.date(fromDay: row.string("month")) else { return }
            let value = owner.monthlyAllocation(for: month)
                ?? insert(BudgetGroupMonthlyAllocation(monthStart: month, amount: 0)) { $0.group = owner }
            value.amount = row.decimal("amount") ?? 0
        }
    }

    private func insert<Model: PersistentModel>(_ model: Model, configure: (Model) -> Void) -> Model {
        context.insert(model)
        configure(model)
        return model
    }

    /// The plan and date of an automatically booked rate. An app that does not
    /// know plans deletes the booking without noting the date as skipped.
    func automaticRate(rowKey: String) throws -> (plan: UUID, date: Date)? {
        guard let id = UUID(uuidString: rowKey), let item = try transaction(id),
              item.fixedCostBookingAutomatic == true,
              let date = item.fixedCostOccurrenceDate,
              let plan = try fixedCost(item.fixedCostID), plan.isInstallment else { return nil }
        return (plan.id, date)
    }

    /// Keeps a deleted rate from being booked again.
    func skip(_ date: Date, inPlan id: UUID) throws {
        guard let plan = try fixedCost(id),
              !SkippedOccurrences.contains(date, in: plan.skippedOccurrences) else { return }
        plan.skippedOccurrences = SkippedOccurrences.adding(date, to: plan.skippedOccurrences)
    }

    /// Removes the local copy of a row another device deleted.
    func delete(rowKey: String, table: SyncTable, household: UUID) throws {
        guard let id = UUID(uuidString: rowKey) else { return }
        switch table {
        case .households:
            // Never remove a whole area automatically.
            return
        case .budgets: if let value = try budget(id) { context.delete(value) }
        // Each table only removes its own kind.
        case .fixedCosts:
            if let value = try fixedCost(id), !value.isInstallment { context.delete(value) }
        case .installmentPlans:
            if let value = try fixedCost(id), value.isInstallment { context.delete(value) }
        case .savingsGoals: if let value = try goal(id) { context.delete(value) }
        case .transactions: if let value = try transaction(id) { context.delete(value) }
        case .contributions: if let value = try contribution(id) { context.delete(value) }
        case .allocations:
            for value in try group(household)?.monthlyAllocations ?? []
            where Self.allocationID(household: household, month: value.monthStart) == id {
                context.delete(value)
            }
        }
    }
}
