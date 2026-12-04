import CloudKit
import Foundation
import SwiftData

struct SharedBudgetAreaSnapshot: Codable {
    private static let maximumPayloadSize = 900 * 1024

    struct Group: Codable {
        let id: UUID
        let name: String
        let iconName: String
        let iconColorHex: String
        let sortOrder: Int
        let isArchived: Bool
        let createdAt: Date
        let updatedAt: Date
        let standardMonthlyBudget: Decimal
        let greenBudgetThreshold: Int?
        let orangeBudgetThreshold: Int?
        // Optional for backwards compatibility with older shared payloads.
        let roundUpTransactionsEnabled: Bool?
        let roundUpReserveID: UUID?
    }

    struct Allocation: Codable {
        let monthStart: Date
        // Optional keeps payloads written before the timezone-safe key was
        // introduced readable.
        let monthKey: String?
        let amount: Decimal
        let createdAt: Date
        let updatedAt: Date
    }

    struct Budget: Codable {
        let id: UUID
        let name: String
        let iconName: String
        let iconColorHex: String
        let limit: Decimal
        let includesFixedCosts: Bool
        let sortOrder: Int
        let isArchived: Bool
        let createdAt: Date
        let updatedAt: Date
    }

    struct Transaction: Codable {
        let id: UUID
        let title: String
        let amount: Decimal
        let date: Date
        let note: String
        let typeRawValue: String
        let fixedCostID: UUID?
        let fixedCostOccurrenceDate: Date?
        let fixedCostBookingAutomatic: Bool?
        let savingsGoalCoveredAmount: Decimal?
        let savingsGoalID: UUID?
        let savingsGoalOccurrenceDate: Date?
        let savingsContributionID: UUID?
        let budgetID: UUID?
        // Optional keeps snapshots created by older app versions readable.
        let updatedAt: Date?
        let receiptFilename: String?
        let receiptRecordName: String?
        // Kept for backwards compatibility with snapshots created before
        // receipts were moved into separate CKAsset records.
        let receiptData: Data?
        let roundUpOriginalAmount: Decimal?
        let roundUpSavingsContributionID: UUID?
        let createdAt: Date?
    }

    struct FixedCost: Codable {
        let id: UUID
        let title: String
        let amount: Decimal
        let frequencyRawValue: String
        let scheduleRawValue: String
        let anchorDate: Date
        let configurationEffectiveDate: Date?
        let dayOfMonth: Int
        let automaticBooking: Bool
        let reminderEnabled: Bool
        let isPaused: Bool
        let pauseUntil: Date?
        let note: String
        let createdAt: Date
        let updatedAt: Date
        let budgetID: UUID?
        // Optional: snapshots from older versions do not carry it.
        var skippedOccurrences: String? = nil
    }

    struct SavingsGoal: Codable {
        let id: UUID
        let name: String
        let typeRawValue: String
        let targetAmount: Decimal?
        let targetDate: Date?
        let contributionAmount: Decimal
        let frequencyRawValue: String
        let scheduleRawValue: String
        let anchorDate: Date
        let dayOfMonth: Int
        let automaticBooking: Bool
        let note: String
        let iconName: String
        let iconColorHex: String
        let sortOrder: Int
        let isArchived: Bool
        let createdAt: Date
        let updatedAt: Date
        let budgetID: UUID?
        let fixedCostID: UUID?
        var skippedOccurrences: String? = nil
    }

    struct Contribution: Codable {
        let id: UUID
        let amount: Decimal
        let date: Date
        // Optional keeps snapshots created before contribution timestamps readable.
        let updatedAt: Date?
        let note: String
        let automatic: Bool
        let occurrenceDate: Date?
        let transactionID: UUID?
        let goalID: UUID
    }

    let group: Group
    let allocations: [Allocation]
    let budgets: [Budget]
    let transactions: [Transaction]
    let fixedCosts: [FixedCost]
    let savingsGoals: [SavingsGoal]
    let contributions: [Contribution]
    // Optional keeps snapshots created before tombstones were introduced readable.
    let tombstones: [SharedBudgetAreaTombstone]?

    init(group: BudgetGroup) {
        self.group = Group(
            id: group.id,
            name: group.name,
            iconName: group.iconName,
            iconColorHex: group.iconColorHex,
            sortOrder: group.sortOrder,
            isArchived: group.isArchived,
            createdAt: group.createdAt,
            updatedAt: group.updatedAt,
            standardMonthlyBudget: group.standardMonthlyBudget,
            greenBudgetThreshold: group.greenBudgetThreshold,
            orangeBudgetThreshold: group.orangeBudgetThreshold,
            roundUpTransactionsEnabled: group.roundUpTransactionsEnabled,
            roundUpReserveID: group.roundUpReserveID
        )
        self.allocations = (group.monthlyAllocations ?? []).map {
            Allocation(
                monthStart: $0.monthStart,
                monthKey: CloudKitSharedAreaService.monthKey(for: $0.monthStart),
                amount: $0.amount,
                createdAt: $0.createdAt,
                updatedAt: $0.updatedAt
            )
        }
        let groupBudgets = group.budgets ?? []
        self.budgets = groupBudgets.map {
            Budget(
                id: $0.id,
                name: $0.name,
                iconName: $0.iconName,
                iconColorHex: $0.iconColorHex,
                limit: $0.limit,
                includesFixedCosts: $0.includesFixedCosts,
                sortOrder: $0.sortOrder,
                isArchived: $0.isArchived,
                createdAt: $0.createdAt,
                updatedAt: $0.updatedAt
            )
        }
        self.transactions = (group.transactions ?? []).map {
            Transaction(
                id: $0.id,
                title: $0.title,
                amount: $0.amount,
                date: $0.date,
                note: $0.note,
                typeRawValue: $0.typeRawValue,
                fixedCostID: $0.fixedCostID,
                fixedCostOccurrenceDate: $0.fixedCostOccurrenceDate,
                fixedCostBookingAutomatic: $0.fixedCostBookingAutomatic,
                savingsGoalCoveredAmount: $0.savingsGoalCoveredAmount,
                savingsGoalID: $0.savingsGoalID,
                savingsGoalOccurrenceDate: $0.savingsGoalOccurrenceDate,
                savingsContributionID: $0.savingsContributionID,
                budgetID: $0.budget?.id,
                updatedAt: $0.updatedAt,
                receiptFilename: $0.receiptFilename,
                // A legacy receipt may still exist only as a filename while
                // its bytes are temporarily unavailable. Keep the reference
                // in that case so a newer local snapshot cannot erase a
                // valid receipt asset from another device. An explicit
                // removal clears both filename and data and therefore clears
                // the reference as well.
                receiptRecordName: $0.receiptRecordName
                    ?? (($0.receiptData != nil || $0.receiptFilename != nil)
                        ? "receipt-\($0.id.uuidString)"
                        : nil),
                receiptData: nil,
                roundUpOriginalAmount: $0.roundUpOriginalAmount,
                roundUpSavingsContributionID: $0.roundUpSavingsContributionID,
                createdAt: $0.createdAt
            )
        }
        self.fixedCosts = (group.fixedCosts ?? []).map {
            FixedCost(
                id: $0.id,
                title: $0.title,
                amount: $0.amount,
                frequencyRawValue: $0.frequencyRawValue,
                scheduleRawValue: $0.scheduleRawValue,
                anchorDate: $0.anchorDate,
                configurationEffectiveDate: $0.configurationEffectiveDate,
                dayOfMonth: $0.dayOfMonth,
                automaticBooking: $0.automaticBooking,
                reminderEnabled: $0.reminderEnabled,
                isPaused: $0.isPaused,
                pauseUntil: $0.pauseUntil,
                note: $0.note,
                createdAt: $0.createdAt,
                updatedAt: $0.updatedAt,
                budgetID: $0.budget?.id,
                skippedOccurrences: $0.skippedOccurrences
            )
        }
        self.savingsGoals = (group.savingsGoals ?? []).map {
            SavingsGoal(
                id: $0.id,
                name: $0.name,
                typeRawValue: $0.typeRawValue,
                targetAmount: $0.targetAmount,
                targetDate: $0.targetDate,
                contributionAmount: $0.contributionAmount,
                frequencyRawValue: $0.frequencyRawValue,
                scheduleRawValue: $0.scheduleRawValue,
                anchorDate: $0.anchorDate,
                dayOfMonth: $0.dayOfMonth,
                automaticBooking: $0.automaticBooking,
                note: $0.note,
                iconName: $0.iconName,
                iconColorHex: $0.iconColorHex,
                sortOrder: $0.sortOrder,
                isArchived: $0.isArchived,
                createdAt: $0.createdAt,
                updatedAt: $0.updatedAt,
                budgetID: $0.budget?.id,
                fixedCostID: $0.fixedCost?.id,
                skippedOccurrences: $0.skippedOccurrences
            )
        }
        self.contributions = (group.savingsGoals ?? []).flatMap { goal in
            (goal.contributions ?? []).map {
                Contribution(
                    id: $0.id,
                    amount: $0.amount,
                    date: $0.date,
                    updatedAt: $0.updatedAt,
                    note: $0.note,
                    automatic: $0.automatic,
                    occurrenceDate: $0.occurrenceDate,
                    transactionID: $0.transactionID,
                    goalID: goal.id
                )
            }
        }
        let liveKeys: Set<String> = Set(
            (group.monthlyAllocations ?? []).map {
                "allocation:\(CloudKitSharedAreaService.allocationKey(for: $0.monthStart))"
            }
            + (group.budgets ?? []).map { "budget:\($0.id.uuidString)" }
            + (group.transactions ?? []).map { "transaction:\($0.id.uuidString)" }
            + (group.fixedCosts ?? []).map { "fixedCost:\($0.id.uuidString)" }
            + (group.savingsGoals ?? []).map { "savingsGoal:\($0.id.uuidString)" }
            + (group.savingsGoals ?? []).flatMap { goal in
                (goal.contributions ?? []).map { "contribution:\($0.id.uuidString)" }
            }
        )
        // A failed local save can leave a deleted object in the context. Do
        // not publish its tombstone while the object is still present.
        self.tombstones = SharedBudgetAreaDeletionStore.load(for: group.id).filter {
            !liveKeys.contains("\($0.kind.rawValue):\($0.key)")
        }
    }

    private init(
        group: Group,
        allocations: [Allocation],
        budgets: [Budget],
        transactions: [Transaction],
        fixedCosts: [FixedCost],
        savingsGoals: [SavingsGoal],
        contributions: [Contribution],
        tombstones: [SharedBudgetAreaTombstone]
    ) {
        self.group = group
        self.allocations = allocations
        self.budgets = budgets
        self.transactions = transactions
        self.fixedCosts = fixedCosts
        self.savingsGoals = savingsGoals
        self.contributions = contributions
        self.tombstones = tombstones
    }

    private var effectiveTombstones: [SharedBudgetAreaTombstone] {
        tombstones ?? []
    }

    /// Merges two complete snapshots without losing records created on the
    /// other device. `self` is the remote snapshot and `other` is local.
    /// Records with the same identifier use the newest modification date;
    /// local data wins ties so a just-created local record is retained.
    func merged(with other: SharedBudgetAreaSnapshot) -> SharedBudgetAreaSnapshot {
        let mergedGroup = other.group.updatedAt >= group.updatedAt ? other.group : group
        let mergedTombstones = Self.mergeTombstones(
            remote: effectiveTombstones,
            local: other.effectiveTombstones
        )

        return SharedBudgetAreaSnapshot(
            group: mergedGroup,
            allocations: Self.merge(
                remote: allocations,
                local: other.allocations,
                key: { $0.monthKey ?? CloudKitSharedAreaService.monthKey(for: $0.monthStart) },
                modified: { $0.updatedAt }
            ).filter { !Self.isDeleted($0.monthStart, kind: .allocation, tombstones: mergedTombstones, modified: $0.updatedAt) },
            budgets: Self.merge(
                remote: budgets,
                local: other.budgets,
                key: { $0.id },
                modified: { $0.updatedAt }
            ).filter { !Self.isDeleted($0.id.uuidString, kind: .budget, tombstones: mergedTombstones, modified: $0.updatedAt) },
            transactions: Self.merge(
                remote: transactions,
                local: other.transactions,
                key: { $0.id },
                modified: { $0.updatedAt ?? $0.date }
            ).filter { !Self.isDeleted($0.id.uuidString, kind: .transaction, tombstones: mergedTombstones, modified: $0.updatedAt ?? $0.date) },
            fixedCosts: Self.merge(
                remote: fixedCosts,
                local: other.fixedCosts,
                key: { $0.id },
                modified: { $0.updatedAt }
            ).filter { !Self.isDeleted($0.id.uuidString, kind: .fixedCost, tombstones: mergedTombstones, modified: $0.updatedAt) },
            savingsGoals: Self.merge(
                remote: savingsGoals,
                local: other.savingsGoals,
                key: { $0.id },
                modified: { $0.updatedAt }
            ).filter { !Self.isDeleted($0.id.uuidString, kind: .savingsGoal, tombstones: mergedTombstones, modified: $0.updatedAt) },
            contributions: Self.merge(
                remote: contributions,
                local: other.contributions,
                key: { $0.id },
                modified: { $0.updatedAt ?? $0.date }
            ).filter { !Self.isDeleted($0.id.uuidString, kind: .contribution, tombstones: mergedTombstones, modified: $0.updatedAt ?? $0.date) },
            tombstones: mergedTombstones
        )
    }

    private static func mergeTombstones(
        remote: [SharedBudgetAreaTombstone],
        local: [SharedBudgetAreaTombstone]
    ) -> [SharedBudgetAreaTombstone] {
        var merged: [String: SharedBudgetAreaTombstone] = [:]
        for tombstone in remote + local {
            let key = tombstone.kind.rawValue + ":" + tombstone.key
            if merged[key]?.deletedAt ?? .distantPast <= tombstone.deletedAt {
                merged[key] = tombstone
            }
        }
        return merged.values.sorted { $0.deletedAt < $1.deletedAt }
    }

    private static func isDeleted(
        _ key: String,
        kind: SharedBudgetAreaRecordKind,
        tombstones: [SharedBudgetAreaTombstone],
        modified: Date
    ) -> Bool {
        guard let tombstone = tombstones.last(where: { $0.key == key && $0.kind == kind }) else {
            return false
        }
        return tombstone.deletedAt >= modified
    }

    private static func isDeleted(
        _ monthStart: Date,
        kind: SharedBudgetAreaRecordKind,
        tombstones: [SharedBudgetAreaTombstone],
        modified: Date
    ) -> Bool {
        return isDeleted(
            CloudKitSharedAreaService.allocationKey(for: monthStart),
            kind: kind,
            tombstones: tombstones,
            modified: modified
        ) || isDeleted(
            CloudKitSharedAreaService.legacyAllocationKey(for: monthStart),
            kind: kind,
            tombstones: tombstones,
            modified: modified
        )
    }

    private static func merge<Item, Key: Hashable>(
        remote: [Item],
        local: [Item],
        key: (Item) -> Key,
        modified: (Item) -> Date
    ) -> [Item] {
        // Duplicate keys can exist in a payload (for example two allocations
        // for the same month created on two devices). Keep the newest one
        // instead of trapping.
        var merged = Dictionary(
            remote.map { (key($0), $0) },
            uniquingKeysWith: { first, second in modified(first) >= modified(second) ? first : second }
        )

        for item in local {
            guard let existing = merged[key(item)] else {
                merged[key(item)] = item
                continue
            }
            if modified(item) >= modified(existing) {
                merged[key(item)] = item
            }
        }

        return merged.values.sorted {
            String(describing: key($0)) < String(describing: key($1))
        }
    }

    /// Marker for zlib-compressed payloads. Plain JSON starts with `{`, so the
    /// two formats can never be confused.
    private static let compressedPayloadMarker = Data("ELZ1".utf8)

    func encodedData() throws -> Data {
        let data = try JSONEncoder().encode(self)
        // Keep plain JSON as long as it fits, so devices that run an older
        // app version can still read the shared area.
        if data.count <= Self.maximumPayloadSize {
            return data
        }
        // CloudKit limits a record to about 1 MB. JSON compresses very well,
        // so compress before giving up on the shared area.
        let compressed = try (data as NSData).compressed(using: .zlib) as Data
        let payload = Self.compressedPayloadMarker + compressed
        guard payload.count <= Self.maximumPayloadSize else {
            throw SharedBudgetAreaError.payloadTooLarge(payload.count)
        }
        return payload
    }

    static func decode(_ data: Data) throws -> SharedBudgetAreaSnapshot {
        if data.starts(with: compressedPayloadMarker) {
            let body = data.dropFirst(compressedPayloadMarker.count)
            let json = try (Data(body) as NSData).decompressed(using: .zlib) as Data
            return try JSONDecoder().decode(Self.self, from: json)
        }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func apply(to modelContext: ModelContext) throws -> BudgetGroup {
        let groupID = self.group.id
        let group = try modelContext.fetch(FetchDescriptor<BudgetGroup>(predicate: #Predicate { $0.id == groupID })).first ?? BudgetGroup()
        group.id = self.group.id
        group.name = self.group.name
        group.iconName = self.group.iconName
        group.iconColorHex = self.group.iconColorHex
        group.sortOrder = self.group.sortOrder
        group.isArchived = self.group.isArchived
        group.createdAt = self.group.createdAt
        group.updatedAt = self.group.updatedAt
        group.standardMonthlyBudget = self.group.standardMonthlyBudget
        group.greenBudgetThreshold = self.group.greenBudgetThreshold ?? 70
        group.orangeBudgetThreshold = self.group.orangeBudgetThreshold ?? 100
        group.roundUpTransactionsEnabled = self.group.roundUpTransactionsEnabled ?? false
        group.roundUpReserveID = self.group.roundUpReserveID
        if group.modelContext == nil { modelContext.insert(group) }

        let storedTombstones = try modelContext.fetch(
            FetchDescriptor<SharedBudgetAreaTombstoneRecord>(
                predicate: #Predicate { $0.groupID == groupID }
            )
        )
        for tombstone in effectiveTombstones {
            let alreadyStored = storedTombstones.contains {
                $0.key == tombstone.key
                    && $0.kindRawValue == tombstone.kind.rawValue
                    && $0.deletedAt >= tombstone.deletedAt
            }
            if !alreadyStored {
                modelContext.insert(
                    SharedBudgetAreaTombstoneRecord(
                        groupID: groupID,
                        key: tombstone.key,
                        kind: tombstone.kind,
                        deletedAt: tombstone.deletedAt
                    )
                )
            }
        }

        for tombstone in effectiveTombstones {
            switch tombstone.kind {
            case .allocation:
                for allocation in (group.monthlyAllocations ?? []) where
                    (CloudKitSharedAreaService.allocationKey(for: allocation.monthStart) == tombstone.key
                        || CloudKitSharedAreaService.legacyAllocationKey(for: allocation.monthStart) == tombstone.key) &&
                    tombstone.deletedAt >= allocation.updatedAt {
                    modelContext.delete(allocation)
                }
            case .budget:
                for budget in (group.budgets ?? []) where
                    budget.id.uuidString == tombstone.key && tombstone.deletedAt >= budget.updatedAt {
                    modelContext.delete(budget)
                }
            case .transaction:
                for transaction in (group.transactions ?? []) where
                    transaction.id.uuidString == tombstone.key && tombstone.deletedAt >= transaction.updatedAt {
                    modelContext.delete(transaction)
                }
            case .fixedCost:
                for fixedCost in (group.fixedCosts ?? []) where
                    fixedCost.id.uuidString == tombstone.key && tombstone.deletedAt >= fixedCost.updatedAt {
                    modelContext.delete(fixedCost)
                }
            case .savingsGoal:
                for goal in (group.savingsGoals ?? []) where
                    goal.id.uuidString == tombstone.key && tombstone.deletedAt >= goal.updatedAt {
                    modelContext.delete(goal)
                }
            case .contribution:
                for goal in (group.savingsGoals ?? []) {
                    for contribution in (goal.contributions ?? []) where
                        contribution.id.uuidString == tombstone.key && tombstone.deletedAt >= contribution.updatedAt {
                        modelContext.delete(contribution)
                    }
                }
            }
        }

        // Never replace the complete child graph on a pull. A replacement
        // would delete receipts and locally-created records when the other
        // device uploads an older snapshot. Update by stable IDs instead and
        // keep records absent from an older payload until an explicit delete
        // protocol exists.
        var budgetMap = Dictionary((group.budgets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for item in budgets {
            let budget = budgetMap[item.id] ?? ElyraBudget.Budget(group: group)
            budget.id = item.id
            budget.name = item.name
            budget.iconName = item.iconName
            budget.iconColorHex = item.iconColorHex
            budget.limit = item.limit
            budget.includesFixedCosts = item.includesFixedCosts
            budget.group = group
            budget.sortOrder = item.sortOrder
            budget.isArchived = item.isArchived
            budget.createdAt = item.createdAt
            budget.updatedAt = item.updatedAt
            if budget.modelContext == nil { modelContext.insert(budget) }
            budgetMap[item.id] = budget
        }

        for item in allocations {
            let normalizedMonth = item.monthKey.flatMap(CloudKitSharedAreaService.canonicalMonthStart(for:))
                ?? Calendar.current.dateInterval(of: .month, for: item.monthStart)?.start
                ?? item.monthStart
            let allocationKey = item.monthKey ?? CloudKitSharedAreaService.allocationKey(for: normalizedMonth)
            let allocation = (group.monthlyAllocations ?? []).first {
                CloudKitSharedAreaService.allocationKey(for: $0.monthStart) == allocationKey
            } ?? BudgetGroupMonthlyAllocation(monthStart: normalizedMonth, amount: item.amount, group: group)
            allocation.group = group
            allocation.monthStart = normalizedMonth
            allocation.amount = item.amount
            allocation.createdAt = item.createdAt
            allocation.updatedAt = item.updatedAt
            if allocation.modelContext == nil { modelContext.insert(allocation) }
        }

        var fixedCostMap = Dictionary((group.fixedCosts ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for item in fixedCosts {
            let fixedCost = fixedCostMap[item.id] ?? ElyraBudget.FixedCost(group: group)
            fixedCost.id = item.id
            fixedCost.title = item.title
            fixedCost.amount = item.amount
            fixedCost.frequencyRawValue = item.frequencyRawValue
            fixedCost.scheduleRawValue = item.scheduleRawValue
            fixedCost.anchorDate = item.anchorDate
            fixedCost.configurationEffectiveDate = item.configurationEffectiveDate
            fixedCost.dayOfMonth = item.dayOfMonth
            fixedCost.automaticBooking = item.automaticBooking
            fixedCost.reminderEnabled = item.reminderEnabled
            fixedCost.isPaused = item.isPaused
            fixedCost.pauseUntil = item.pauseUntil
            fixedCost.note = item.note
            if let skipped = item.skippedOccurrences { fixedCost.skippedOccurrences = skipped }
            fixedCost.budget = item.budgetID.flatMap { budgetMap[$0] }
            fixedCost.group = group
            fixedCost.createdAt = item.createdAt
            fixedCost.updatedAt = item.updatedAt
            if fixedCost.modelContext == nil { modelContext.insert(fixedCost) }
            fixedCostMap[item.id] = fixedCost
        }

        var goalMap = Dictionary((group.savingsGoals ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for item in savingsGoals {
            let goal = goalMap[item.id] ?? ElyraBudget.SavingsGoal(group: group)
            goal.id = item.id
            goal.name = item.name
            goal.typeRawValue = item.typeRawValue
            goal.targetAmount = item.targetAmount
            goal.targetDate = item.targetDate
            goal.contributionAmount = item.contributionAmount
            goal.frequencyRawValue = item.frequencyRawValue
            goal.scheduleRawValue = item.scheduleRawValue
            goal.anchorDate = item.anchorDate
            goal.dayOfMonth = item.dayOfMonth
            goal.automaticBooking = item.automaticBooking
            goal.note = item.note
            if let skipped = item.skippedOccurrences { goal.skippedOccurrences = skipped }
            goal.iconName = item.iconName
            goal.iconColorHex = item.iconColorHex
            goal.sortOrder = item.sortOrder
            goal.isArchived = item.isArchived
            goal.budget = item.budgetID.flatMap { budgetMap[$0] }
            goal.fixedCost = item.fixedCostID.flatMap { fixedCostMap[$0] }
            goal.group = group
            goal.createdAt = item.createdAt
            goal.updatedAt = item.updatedAt
            if goal.modelContext == nil { modelContext.insert(goal) }
            goalMap[item.id] = goal
        }

        for item in contributions {
            guard let goal = goalMap[item.goalID] else { continue }
            let contribution = (goal.contributions ?? []).first { $0.id == item.id }
                ?? SavingsContribution(amount: item.amount, goal: goal)
            contribution.id = item.id
            contribution.amount = item.amount
            contribution.date = item.date
            contribution.updatedAt = item.updatedAt ?? item.date
            contribution.note = item.note
            contribution.automatic = item.automatic
            contribution.occurrenceDate = item.occurrenceDate
            contribution.goal = goal
            contribution.transactionID = item.transactionID
            if contribution.modelContext == nil { modelContext.insert(contribution) }
        }

        for item in transactions {
            let transaction = (group.transactions ?? []).first { $0.id == item.id }
                ?? ElyraBudget.Transaction(group: group)
            transaction.id = item.id
            transaction.title = item.title
            transaction.amount = item.amount
            transaction.date = item.date
            transaction.note = item.note
            transaction.typeRawValue = item.typeRawValue
            transaction.budget = item.budgetID.flatMap { budgetMap[$0] }
            transaction.group = group
            transaction.fixedCostID = item.fixedCostID
            transaction.fixedCostOccurrenceDate = item.fixedCostOccurrenceDate
            transaction.fixedCostBookingAutomatic = item.fixedCostBookingAutomatic
            transaction.savingsGoalCoveredAmount = item.savingsGoalCoveredAmount
            transaction.savingsGoalID = item.savingsGoalID
            transaction.savingsGoalOccurrenceDate = item.savingsGoalOccurrenceDate
            transaction.savingsContributionID = item.savingsContributionID
            // Older payloads do not contain these fields. Keep the local
            // value in that case instead of interpreting a missing field as
            // an instruction to erase a receipt or round-up relation.
            if item.updatedAt != nil {
                // The snapshot comes from another device; its name must not leave the receipt folder.
                transaction.receiptFilename = item.receiptFilename.map(TransactionReceiptService.safeFilename)
                transaction.receiptRecordName = item.receiptRecordName
                if item.receiptData != nil || item.receiptRecordName == nil {
                    transaction.receiptData = item.receiptData
                }
            }
            // `updatedAt == nil` identifies a legacy payload. Current
            // snapshots must be allowed to clear an optional round-up link;
            // otherwise a deletion on one device survives on the other.
            if item.updatedAt != nil {
                transaction.roundUpOriginalAmount = item.roundUpOriginalAmount
                transaction.roundUpSavingsContributionID = item.roundUpSavingsContributionID
            }
            transaction.createdAt = item.createdAt ?? transaction.createdAt
            transaction.updatedAt = item.updatedAt ?? item.date
            if transaction.modelContext == nil { modelContext.insert(transaction) }
        }

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        // Keep the UserDefaults projection in sync only after SwiftData has
        // committed. A failed save must not publish deletion metadata that is
        // absent from the local synchronized store.
        for tombstone in effectiveTombstones {
            SharedBudgetAreaDeletionStore.record(tombstone, for: groupID)
        }
        return group
    }
}
