import Foundation
import SwiftData

/// A portable, local backup of the user's own Elyra Budget data.
/// Sharing metadata is intentionally not included; the records are imported
/// into the current store and can then be shared again.
struct ElyraBudgetBackup: Codable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let exportedAt: Date
    let profiles: [ProfileBackup]
    let groups: [GroupBackup]
    let allocations: [AllocationBackup]
    let budgets: [BudgetBackup]
    let fixedCosts: [FixedCostBackup]
    let savingsGoals: [SavingsGoalBackup]
    let contributions: [ContributionBackup]
    let transactions: [TransactionBackup]
    /// Installment plans. Under a key of their own, so older apps do not turn
    /// them into fixed costs without an end. Missing in older backups.
    var installmentPlans: [FixedCostBackup]? = nil
}

struct ProfileBackup: Codable {
    let name: String
    let appearanceRawValue: String
    let accentColorRawValue: String
    let customAccentHex: String
    let currencyRawValue: String
    let greenBudgetThreshold: Int
    let orangeBudgetThreshold: Int
    let budgetNotificationsEnabled: Bool
    let savingsContributionNotificationsEnabled: Bool
    let syncErrorNotificationsEnabled: Bool
    let savingsGoalCompletionNotificationsEnabled: Bool
    let automaticBookingFailureNotificationsEnabled: Bool
    let monthlySummaryNotificationsEnabled: Bool
    let forecastRiskNotificationsEnabled: Bool
    let overdueFixedCostNotificationsEnabled: Bool
    let syncRecoveryNotificationsEnabled: Bool
    let feedbackStatusNotificationsEnabled: Bool
    let unusualExpenseNotificationsEnabled: Bool
    let dailyDigestNotificationsEnabled: Bool
    /// No longer used. Version 1.6.0 and older read it as a required value,
    /// so new backups keep writing `false`. It is ignored on import.
    let appLockEnabled: Bool?
    let notificationQuietHoursEnabled: Bool
    let notificationQuietHoursStart: Int
    let notificationQuietHoursEnd: Int
    let createdAt: Date
    let updatedAt: Date
}

struct GroupBackup: Codable {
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
    let roundUpTransactionsEnabled: Bool
    let roundUpReserveID: UUID?
    /// The currency of the area. Missing in backups from before areas had one:
    /// they take the currency of the person's profile in the backup.
    let currencyRawValue: String?
}

struct AllocationBackup: Codable {
    let groupID: UUID
    let monthStart: Date
    let amount: Decimal
    let createdAt: Date
    let updatedAt: Date
}

struct BudgetBackup: Codable {
    let id: UUID
    let name: String
    let iconName: String
    let iconColorHex: String
    let limit: Decimal
    let includesFixedCosts: Bool
    let groupID: UUID?
    let sortOrder: Int
    let isArchived: Bool
    let createdAt: Date
    let updatedAt: Date
    /// Missing in older backups.
    let archivedAt: Date?
    /// Missing in older backups.
    let pausedPeriods: String?
    /// Missing in older backups.
    let limitHistory: String?
    let isHidden: Bool?
}

struct FixedCostBackup: Codable {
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
    var budgetID: UUID?
    let groupID: UUID?
    let createdAt: Date
    let updatedAt: Date
    // Optional: backups from older versions do not carry it.
    var skippedOccurrences: String? = nil
    // Only set for installment plans.
    var installmentTotal: Decimal? = nil
    var installmentPaidBeforeAmount: Decimal? = nil
    var installmentPaidBeforeCount: Int? = nil
}

struct SavingsGoalBackup: Codable {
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
    let groupID: UUID?
    let budgetID: UUID?
    let fixedCostID: UUID?
    let createdAt: Date
    let updatedAt: Date
    // Optional: backups from older versions do not carry it.
    var skippedOccurrences: String? = nil
}

struct ContributionBackup: Codable {
    let id: UUID
    let amount: Decimal
    let date: Date
    /// Optional so backups created before contribution timestamps remain readable.
    let updatedAt: Date?
    let note: String
    let automatic: Bool
    let occurrenceDate: Date?
    let goalID: UUID?
    let transactionID: UUID?
}

struct TransactionBackup: Codable {
    let id: UUID
    let title: String
    let amount: Decimal
    let date: Date
    let note: String
    let receiptFilename: String?
    let receiptRecordName: String?
    let receiptData: Data?
    let typeRawValue: String
    let budgetID: UUID?
    let groupID: UUID?
    let fixedCostID: UUID?
    let fixedCostOccurrenceDate: Date?
    let fixedCostBookingAutomatic: Bool?
    let savingsGoalCoveredAmount: Decimal?
    let savingsGoalID: UUID?
    let savingsContributionID: UUID?
    let savingsGoalOccurrenceDate: Date?
    let roundUpOriginalAmount: Decimal?
    let roundUpSavingsContributionID: UUID?
    let createdAt: Date
    let updatedAt: Date
}

enum ElyraBudgetBackupError: LocalizedError {
    case invalidFile
    case unsupportedVersion(Int)
    case cleanupFailed(Error)
    case saveFailed(Error)

    var errorDescription: String? {
        switch self {
        case .invalidFile:
            return String(localized: "Die Sicherungsdatei ist ungültig oder unvollständig.")
        case .unsupportedVersion(let version):
            return String(localized: "Diese Sicherungsdatei benötigt eine neuere App-Version (Version \(version)).")
        case .cleanupFailed(let error):
            return String(localized: "Die bestehenden Daten konnten vor dem Import nicht sicher vorbereitet werden: \(error.localizedDescription)")
        case .saveFailed(let error):
            return String(localized: "Die importierten Daten konnten nicht gespeichert werden: \(error.localizedDescription)")
        }
    }
}

@MainActor
enum ElyraBudgetBackupService {
    static func exportData(from modelContext: ModelContext) throws -> Data {
        let costs = try modelContext.fetch(FetchDescriptor<FixedCost>())
        let backup = ElyraBudgetBackup(
            schemaVersion: ElyraBudgetBackup.currentSchemaVersion,
            exportedAt: .now,
            profiles: try modelContext.fetch(FetchDescriptor<UserSettings>()).map(ProfileBackup.init),
            groups: try modelContext.fetch(FetchDescriptor<BudgetGroup>()).map(GroupBackup.init),
            allocations: try modelContext.fetch(FetchDescriptor<BudgetGroupMonthlyAllocation>()).compactMap(AllocationBackup.init),
            budgets: try modelContext.fetch(FetchDescriptor<Budget>()).map(BudgetBackup.init),
            fixedCosts: costs.filter { !$0.isInstallment }.map(FixedCostBackup.init),
            savingsGoals: try modelContext.fetch(FetchDescriptor<SavingsGoal>()).map(SavingsGoalBackup.init),
            contributions: try modelContext.fetch(FetchDescriptor<SavingsContribution>()).map(ContributionBackup.init),
            transactions: try modelContext.fetch(FetchDescriptor<Transaction>()).map(TransactionBackup.init),
            installmentPlans: costs.filter(\.isInstallment).map(FixedCostBackup.init)
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(backup)
    }

    /// Replaces the current local store. This is intentional: it preserves IDs
    /// and relationships and is the reliable mode for moving to a new container.
    static func importData(_ data: Data, into modelContext: ModelContext) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup: ElyraBudgetBackup
        do {
            backup = try decoder.decode(ElyraBudgetBackup.self, from: data)
        } catch {
            throw ElyraBudgetBackupError.invalidFile
        }

        guard backup.schemaVersion <= ElyraBudgetBackup.currentSchemaVersion else {
            throw ElyraBudgetBackupError.unsupportedVersion(backup.schemaVersion)
        }

        guard hasUniqueIDs(backup.groups.map(\.id)),
              hasUniqueIDs(backup.budgets.map(\.id)),
              hasUniqueIDs((backup.fixedCosts + (backup.installmentPlans ?? [])).map(\.id)),
              hasUniqueIDs(backup.savingsGoals.map(\.id)),
              hasUniqueIDs(backup.contributions.map(\.id)),
              hasUniqueIDs(backup.transactions.map(\.id)) else {
            throw ElyraBudgetBackupError.invalidFile
        }
        try validateReferences(in: backup)

        // A backup without the key knows nothing about plans. Those on this
        // device stay, or the next sync would delete them in the account.
        let plans: [FixedCostBackup]
        do {
            plans = try backup.installmentPlans ?? keptPlans(for: backup, in: modelContext)
        } catch {
            throw ElyraBudgetBackupError.cleanupFailed(error)
        }

        // A backup made without a receipt (it was not on that device yet, or
        // attached later) must not remove it: the next sync would delete the
        // file in the account. Android keeps it the same way.
        let receipts: [UUID: KeptReceipt]
        do {
            receipts = try keptReceipts(in: modelContext)
            try deleteCurrentData(from: modelContext)
        } catch {
            throw ElyraBudgetBackupError.cleanupFailed(error)
        }

        let groups = Dictionary(backup.groups.map { item in
            let group = BudgetGroup(name: item.name)
            group.id = item.id
            group.iconName = item.iconName
            group.iconColorHex = item.iconColorHex
            group.sortOrder = item.sortOrder
            group.isArchived = item.isArchived
            group.createdAt = item.createdAt
            group.updatedAt = item.updatedAt
            group.standardMonthlyBudget = item.standardMonthlyBudget
            group.greenBudgetThreshold = item.greenBudgetThreshold ?? 70
            group.orangeBudgetThreshold = item.orangeBudgetThreshold ?? 100
            group.roundUpTransactionsEnabled = item.roundUpTransactionsEnabled
            group.roundUpReserveID = item.roundUpReserveID
            group.currencyRawValue = item.currencyRawValue
                ?? backup.profiles.first?.currencyRawValue
                ?? AppCurrency.eur.rawValue
            modelContext.insert(group)
            return (item.id, group)
        }, uniquingKeysWith: { _, last in last })

        for item in backup.allocations {
            guard let group = groups[item.groupID] else { continue }
            // The backup may come from a device in another time zone.
            let allocation = BudgetGroupMonthlyAllocation(
                monthStart: AllocationMonthKey.canonicalMonthStart(forStored: item.monthStart),
                amount: item.amount,
                group: group
            )
            allocation.createdAt = item.createdAt
            allocation.updatedAt = item.updatedAt
            modelContext.insert(allocation)
        }

        let budgets = Dictionary(backup.budgets.map { item in
            let budget = Budget(name: item.name, group: item.groupID.flatMap { groups[$0] })
            budget.id = item.id
            budget.iconName = item.iconName
            budget.iconColorHex = item.iconColorHex
            budget.limit = item.limit
            budget.includesFixedCosts = item.includesFixedCosts
            budget.sortOrder = item.sortOrder
            budget.isArchived = item.isArchived
            budget.archivedAt = item.archivedAt
            budget.pausedPeriods = item.pausedPeriods ?? ""
            budget.limitHistory = item.limitHistory ?? ""
            budget.isHidden = item.isHidden ?? false
            budget.createdAt = item.createdAt
            budget.updatedAt = item.updatedAt
            modelContext.insert(budget)
            return (item.id, budget)
        }, uniquingKeysWith: { _, last in last })

        let fixedCosts = Dictionary((backup.fixedCosts + plans).map { item in
            let fixedCost = FixedCost(
                title: item.title,
                amount: item.amount,
                frequency: FixedCostFrequency(rawValue: item.frequencyRawValue) ?? .monthly,
                schedule: FixedCostSchedule(rawValue: item.scheduleRawValue) ?? .fixedDay,
                anchorDate: item.anchorDate,
                dayOfMonth: item.dayOfMonth,
                automaticBooking: item.automaticBooking,
                reminderEnabled: item.reminderEnabled,
                budget: item.budgetID.flatMap { budgets[$0] },
                group: item.groupID.flatMap { groups[$0] }
            )
            fixedCost.id = item.id
            fixedCost.configurationEffectiveDate = item.configurationEffectiveDate
            fixedCost.isPaused = item.isPaused
            fixedCost.pauseUntil = item.pauseUntil
            fixedCost.note = item.note
            fixedCost.skippedOccurrences = item.skippedOccurrences ?? ""
            fixedCost.installmentTotal = item.installmentTotal
            fixedCost.installmentPaidBeforeAmount = item.installmentPaidBeforeAmount ?? 0
            fixedCost.installmentPaidBeforeCount = item.installmentPaidBeforeCount ?? 0
            fixedCost.createdAt = item.createdAt
            fixedCost.updatedAt = item.updatedAt
            modelContext.insert(fixedCost)
            return (item.id, fixedCost)
        }, uniquingKeysWith: { _, last in last })

        let savingsGoals = Dictionary(backup.savingsGoals.map { item in
            let goal = SavingsGoal(
                name: item.name,
                type: SavingsGoalType(rawValue: item.typeRawValue) ?? .goal,
                targetAmount: item.targetAmount,
                targetDate: item.targetDate,
                contributionAmount: item.contributionAmount,
                frequency: SavingsFrequency(rawValue: item.frequencyRawValue) ?? .monthly,
                schedule: SavingsSchedule(rawValue: item.scheduleRawValue) ?? .fixedDay,
                anchorDate: item.anchorDate,
                automaticBooking: item.automaticBooking,
                budget: item.budgetID.flatMap { budgets[$0] },
                fixedCost: item.fixedCostID.flatMap { fixedCosts[$0] },
                group: item.groupID.flatMap { groups[$0] }
            )
            goal.id = item.id
            goal.dayOfMonth = item.dayOfMonth
            goal.note = item.note
            goal.skippedOccurrences = item.skippedOccurrences ?? ""
            goal.iconName = item.iconName
            goal.iconColorHex = item.iconColorHex
            goal.sortOrder = item.sortOrder
            goal.isArchived = item.isArchived
            goal.createdAt = item.createdAt
            goal.updatedAt = item.updatedAt
            modelContext.insert(goal)
            return (item.id, goal)
        }, uniquingKeysWith: { _, last in last })

        // A contribution to a goal that is gone went with the goal.
        for item in backup.contributions where item.goalID.map({ savingsGoals[$0] != nil }) ?? true {
            let contribution = SavingsContribution(
                amount: item.amount,
                date: item.date,
                note: item.note,
                automatic: item.automatic,
                occurrenceDate: item.occurrenceDate,
                goal: item.goalID.flatMap { savingsGoals[$0] }
            )
            contribution.id = item.id
            contribution.updatedAt = item.updatedAt ?? item.date
            contribution.transactionID = item.transactionID
            modelContext.insert(contribution)
        }

        for item in backup.transactions {
            let transaction = Transaction(
                title: item.title,
                amount: item.amount,
                date: item.date,
                note: item.note,
                type: TransactionType(rawValue: item.typeRawValue) ?? .expense,
                budget: item.budgetID.flatMap { budgets[$0] },
                group: item.groupID.flatMap { groups[$0] }
            )
            transaction.id = item.id
            // A backup is a file from outside; its names must not leave the receipt folder.
            transaction.receiptFilename = item.receiptFilename.map(TransactionReceiptService.safeFilename)
            transaction.receiptRecordName = item.receiptRecordName
            transaction.receiptData = item.receiptData
            if item.receiptData == nil, let kept = receipts[item.id] {
                transaction.receiptFilename = kept.filename
                transaction.receiptRecordName = kept.recordName
                transaction.receiptData = kept.data
            }
            transaction.fixedCostID = item.fixedCostID
            transaction.fixedCostOccurrenceDate = item.fixedCostOccurrenceDate
            transaction.fixedCostBookingAutomatic = item.fixedCostBookingAutomatic
            transaction.savingsGoalCoveredAmount = item.savingsGoalCoveredAmount
            transaction.savingsGoalID = item.savingsGoalID
            transaction.savingsContributionID = item.savingsContributionID
            transaction.savingsGoalOccurrenceDate = item.savingsGoalOccurrenceDate
            transaction.roundUpOriginalAmount = item.roundUpOriginalAmount
            transaction.roundUpSavingsContributionID = item.roundUpSavingsContributionID
            transaction.createdAt = item.createdAt
            transaction.updatedAt = item.updatedAt
            modelContext.insert(transaction)
        }

        for item in backup.profiles {
            let profile = UserSettings(
                name: item.name,
                appearanceRawValue: item.appearanceRawValue,
                accentColorRawValue: item.accentColorRawValue,
                customAccentHex: item.customAccentHex,
                currencyRawValue: item.currencyRawValue,
                greenBudgetThreshold: item.greenBudgetThreshold,
                orangeBudgetThreshold: item.orangeBudgetThreshold,
                budgetNotificationsEnabled: item.budgetNotificationsEnabled,
                savingsContributionNotificationsEnabled: item.savingsContributionNotificationsEnabled,
                syncErrorNotificationsEnabled: item.syncErrorNotificationsEnabled,
                savingsGoalCompletionNotificationsEnabled: item.savingsGoalCompletionNotificationsEnabled,
                automaticBookingFailureNotificationsEnabled: item.automaticBookingFailureNotificationsEnabled,
                monthlySummaryNotificationsEnabled: item.monthlySummaryNotificationsEnabled,
                forecastRiskNotificationsEnabled: item.forecastRiskNotificationsEnabled,
                overdueFixedCostNotificationsEnabled: item.overdueFixedCostNotificationsEnabled,
                syncRecoveryNotificationsEnabled: item.syncRecoveryNotificationsEnabled,
                feedbackStatusNotificationsEnabled: item.feedbackStatusNotificationsEnabled,
                unusualExpenseNotificationsEnabled: item.unusualExpenseNotificationsEnabled,
                dailyDigestNotificationsEnabled: item.dailyDigestNotificationsEnabled,
                notificationQuietHoursEnabled: item.notificationQuietHoursEnabled,
                notificationQuietHoursStart: item.notificationQuietHoursStart,
                notificationQuietHoursEnd: item.notificationQuietHoursEnd
            )
            profile.createdAt = item.createdAt
            profile.updatedAt = item.updatedAt
            modelContext.insert(profile)
        }

        do {
            try modelContext.save()
        } catch {
            // A failed restore must not leave staged deletes or inserts in the
            // context. Otherwise a later unrelated save could commit the
            // destructive part of this restore.
            modelContext.rollback()
            throw ElyraBudgetBackupError.saveFailed(error)
        }
    }

    /// The plans on this device whose area the backup brings back.
    private static func keptPlans(
        for backup: ElyraBudgetBackup,
        in modelContext: ModelContext
    ) throws -> [FixedCostBackup] {
        let groups = Set(backup.groups.map(\.id))
        let budgets = Set(backup.budgets.map(\.id))
        let taken = Set(backup.fixedCosts.map(\.id))
        return try modelContext.fetch(FetchDescriptor<FixedCost>())
            .filter { $0.isInstallment && !taken.contains($0.id) }
            .filter { $0.group.map { groups.contains($0.id) } ?? false }
            .map { plan in
                var item = FixedCostBackup(plan)
                if let budget = item.budgetID, !budgets.contains(budget) { item.budgetID = nil }
                return item
            }
    }

    private struct KeptReceipt {
        let filename: String?
        let recordName: String?
        let data: Data?
    }

    private static func keptReceipts(in modelContext: ModelContext) throws -> [UUID: KeptReceipt] {
        Dictionary(try modelContext.fetch(FetchDescriptor<Transaction>())
            .filter { $0.receiptFilename != nil || $0.receiptData != nil }
            .map { ($0.id, KeptReceipt(filename: $0.receiptFilename, recordName: $0.receiptRecordName, data: $0.receiptData)) },
            uniquingKeysWith: { _, last in last })
    }

    private static func deleteCurrentData(from modelContext: ModelContext) throws {
        // Fetch everything before staging any deletion so a failed fetch cannot
        // leave a partial destructive restore pending in the context.
        let contributions = try modelContext.fetch(FetchDescriptor<SavingsContribution>())
        let transactions = try modelContext.fetch(FetchDescriptor<Transaction>())
        let goals = try modelContext.fetch(FetchDescriptor<SavingsGoal>())
        let fixedCosts = try modelContext.fetch(FetchDescriptor<FixedCost>())
        let budgets = try modelContext.fetch(FetchDescriptor<Budget>())
        let allocations = try modelContext.fetch(FetchDescriptor<BudgetGroupMonthlyAllocation>())
        let groups = try modelContext.fetch(FetchDescriptor<BudgetGroup>())
        let settings = try modelContext.fetch(FetchDescriptor<UserSettings>())
        let tombstones = try modelContext.fetch(FetchDescriptor<SharedBudgetAreaTombstoneRecord>())

        contributions.forEach(modelContext.delete)
        transactions.forEach(modelContext.delete)
        goals.forEach(modelContext.delete)
        fixedCosts.forEach(modelContext.delete)
        budgets.forEach(modelContext.delete)
        allocations.forEach(modelContext.delete)
        groups.forEach(modelContext.delete)
        settings.forEach(modelContext.delete)
        tombstones.forEach(modelContext.delete)
    }

    private static func hasUniqueIDs(_ ids: [UUID]) -> Bool {
        Set(ids).count == ids.count
    }

    private static func validateReferences(in backup: ElyraBudgetBackup) throws {
        let groupIDs = Set(backup.groups.map(\.id))
        var allocationKeys = Set<String>()
        for allocation in backup.allocations {
            let key = "\(allocation.groupID.uuidString)|\(AllocationMonthKey.storedMonthKey(for: allocation.monthStart))"
            guard allocationKeys.insert(key).inserted else {
                throw ElyraBudgetBackupError.invalidFile
            }
        }

        // Only the area is required. A budget, fixed cost or savings goal may
        // have been deleted on another device while something booked on it was
        // still waiting here: such a reference is dropped on import. The plain
        // UUIDs on transactions and contributions are history links that
        // legitimately outlive their target.
        guard backup.allocations.allSatisfy({ groupIDs.contains($0.groupID) }),
              backup.budgets.allSatisfy({ $0.groupID.map(groupIDs.contains) ?? true }),
              (backup.fixedCosts + (backup.installmentPlans ?? [])).allSatisfy({
                  $0.groupID.map(groupIDs.contains) ?? true
              }),
              backup.savingsGoals.allSatisfy({ $0.groupID.map(groupIDs.contains) ?? true }),
              backup.transactions.allSatisfy({ $0.groupID.map(groupIDs.contains) ?? true }) else {
            throw ElyraBudgetBackupError.invalidFile
        }
    }
}

private extension ProfileBackup {
    init(_ profile: UserSettings) {
        name = profile.name
        appearanceRawValue = profile.appearanceRawValue
        accentColorRawValue = profile.accentColorRawValue
        customAccentHex = profile.customAccentHex
        currencyRawValue = profile.currencyRawValue
        greenBudgetThreshold = profile.greenBudgetThreshold
        orangeBudgetThreshold = profile.orangeBudgetThreshold
        budgetNotificationsEnabled = profile.budgetNotificationsEnabled
        savingsContributionNotificationsEnabled = profile.savingsContributionNotificationsEnabled
        syncErrorNotificationsEnabled = profile.syncErrorNotificationsEnabled
        savingsGoalCompletionNotificationsEnabled = profile.savingsGoalCompletionNotificationsEnabled
        automaticBookingFailureNotificationsEnabled = profile.automaticBookingFailureNotificationsEnabled
        monthlySummaryNotificationsEnabled = profile.monthlySummaryNotificationsEnabled
        forecastRiskNotificationsEnabled = profile.forecastRiskNotificationsEnabled
        overdueFixedCostNotificationsEnabled = profile.overdueFixedCostNotificationsEnabled
        syncRecoveryNotificationsEnabled = profile.syncRecoveryNotificationsEnabled
        feedbackStatusNotificationsEnabled = profile.feedbackStatusNotificationsEnabled
        unusualExpenseNotificationsEnabled = profile.unusualExpenseNotificationsEnabled
        dailyDigestNotificationsEnabled = profile.dailyDigestNotificationsEnabled
        appLockEnabled = false
        notificationQuietHoursEnabled = profile.notificationQuietHoursEnabled
        notificationQuietHoursStart = profile.notificationQuietHoursStart
        notificationQuietHoursEnd = profile.notificationQuietHoursEnd
        createdAt = profile.createdAt
        updatedAt = profile.updatedAt
    }
}

private extension GroupBackup {
    init(_ group: BudgetGroup) {
        id = group.id
        name = group.name
        iconName = group.iconName
        iconColorHex = group.iconColorHex
        sortOrder = group.sortOrder
        isArchived = group.isArchived
        createdAt = group.createdAt
        updatedAt = group.updatedAt
        standardMonthlyBudget = group.standardMonthlyBudget
        greenBudgetThreshold = group.greenBudgetThreshold
        orangeBudgetThreshold = group.orangeBudgetThreshold
        roundUpTransactionsEnabled = group.roundUpTransactionsEnabled
        roundUpReserveID = group.roundUpReserveID
        currencyRawValue = group.currencyRawValue
    }
}

private extension AllocationBackup {
    init?(_ allocation: BudgetGroupMonthlyAllocation) {
        guard let groupID = allocation.group?.id else { return nil }
        self.init(
            groupID: groupID,
            monthStart: allocation.monthStart,
            amount: allocation.amount,
            createdAt: allocation.createdAt,
            updatedAt: allocation.updatedAt
        )
    }
}

private extension BudgetBackup {
    init(_ budget: Budget) {
        id = budget.id
        name = budget.name
        iconName = budget.iconName
        iconColorHex = budget.iconColorHex
        limit = budget.limit
        includesFixedCosts = budget.includesFixedCosts
        groupID = budget.group?.id
        sortOrder = budget.sortOrder
        isArchived = budget.isArchived
        archivedAt = budget.archivedAt
        pausedPeriods = budget.pausedPeriods
        limitHistory = budget.limitHistory
        isHidden = budget.isHidden
        createdAt = budget.createdAt
        updatedAt = budget.updatedAt
    }
}

private extension FixedCostBackup {
    init(_ fixedCost: FixedCost) {
        id = fixedCost.id
        title = fixedCost.title
        amount = fixedCost.amount
        frequencyRawValue = fixedCost.frequencyRawValue
        scheduleRawValue = fixedCost.scheduleRawValue
        anchorDate = fixedCost.anchorDate
        configurationEffectiveDate = fixedCost.configurationEffectiveDate
        dayOfMonth = fixedCost.dayOfMonth
        automaticBooking = fixedCost.automaticBooking
        reminderEnabled = fixedCost.reminderEnabled
        isPaused = fixedCost.isPaused
        pauseUntil = fixedCost.pauseUntil
        note = fixedCost.note
        budgetID = fixedCost.budget?.id
        groupID = fixedCost.group?.id
        createdAt = fixedCost.createdAt
        updatedAt = fixedCost.updatedAt
        skippedOccurrences = fixedCost.skippedOccurrences
        installmentTotal = fixedCost.installmentTotal
        if fixedCost.isInstallment {
            installmentPaidBeforeAmount = fixedCost.installmentPaidBeforeAmount
            installmentPaidBeforeCount = fixedCost.installmentPaidBeforeCount
        }
    }
}

private extension SavingsGoalBackup {
    init(_ goal: SavingsGoal) {
        id = goal.id
        name = goal.name
        typeRawValue = goal.typeRawValue
        targetAmount = goal.targetAmount
        targetDate = goal.targetDate
        contributionAmount = goal.contributionAmount
        frequencyRawValue = goal.frequencyRawValue
        scheduleRawValue = goal.scheduleRawValue
        anchorDate = goal.anchorDate
        dayOfMonth = goal.dayOfMonth
        automaticBooking = goal.automaticBooking
        note = goal.note
        iconName = goal.iconName
        iconColorHex = goal.iconColorHex
        sortOrder = goal.sortOrder
        isArchived = goal.isArchived
        groupID = goal.group?.id
        budgetID = goal.budget?.id
        fixedCostID = goal.fixedCost?.id
        createdAt = goal.createdAt
        updatedAt = goal.updatedAt
        skippedOccurrences = goal.skippedOccurrences
    }
}

private extension ContributionBackup {
    init(_ contribution: SavingsContribution) {
        id = contribution.id
        amount = contribution.amount
        date = contribution.date
        updatedAt = contribution.updatedAt
        note = contribution.note
        automatic = contribution.automatic
        occurrenceDate = contribution.occurrenceDate
        goalID = contribution.goal?.id
        transactionID = contribution.transactionID
    }
}

private extension TransactionBackup {
    init(_ transaction: Transaction) {
        id = transaction.id
        title = transaction.title
        amount = transaction.amount
        date = transaction.date
        note = transaction.note
        receiptFilename = transaction.receiptFilename
        receiptRecordName = transaction.receiptRecordName
            ?? ((transaction.receiptData != nil || transaction.receiptFilename != nil)
                ? "receipt-\(transaction.id.uuidString)"
                : nil)
        receiptData = transaction.receiptData ?? transaction.receiptFilename.flatMap(TransactionReceiptService.data(for:))
        typeRawValue = transaction.typeRawValue
        budgetID = transaction.budget?.id
        groupID = transaction.group?.id
        fixedCostID = transaction.fixedCostID
        fixedCostOccurrenceDate = transaction.fixedCostOccurrenceDate
        fixedCostBookingAutomatic = transaction.fixedCostBookingAutomatic
        savingsGoalCoveredAmount = transaction.savingsGoalCoveredAmount
        savingsGoalID = transaction.savingsGoalID
        savingsContributionID = transaction.savingsContributionID
        savingsGoalOccurrenceDate = transaction.savingsGoalOccurrenceDate
        roundUpOriginalAmount = transaction.roundUpOriginalAmount
        roundUpSavingsContributionID = transaction.roundUpSavingsContributionID
        createdAt = transaction.createdAt
        updatedAt = transaction.updatedAt
    }
}
