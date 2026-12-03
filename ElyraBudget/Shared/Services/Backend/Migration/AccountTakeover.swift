// Account feature: built where ACCOUNT is set (see the project settings).
#if ACCOUNT
import Foundation
import SwiftData

/// Signing in with another account than before: the data on this device is
/// not copied into it without asking.
@MainActor
enum AccountTakeover {
    /// The account the question is open for. Until it is answered, nothing is
    /// synced.
    static let pendingKey = "elyraBudget.account.takeoverPending"

    /// Needed for an account this device has never synced with, on a device
    /// that synced with another account and still holds data. A first sign-in
    /// (also of a new user), a restore on an empty device and signing in again
    /// with the same account never ask.
    static func isNeeded(switched: Bool, otherAccountSynced: Bool, hasSyncMemory: Bool, hasLocalData: Bool) -> Bool {
        switched && otherAccountSynced && !hasSyncMemory && hasLocalData
    }

    /// Whether the memory of a sync with some account other than `user` is here.
    static func otherAccountSynced(besides user: UUID) -> Bool {
        let own = SyncStateStore(user: user).url
        let folder = own.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.contains { $0.hasPrefix("sync-state-") && $0.hasSuffix(".json") && $0 != own.lastPathComponent }
    }

    static func hasLocalData(_ context: ModelContext) -> Bool {
        func any<T: PersistentModel>(_ type: T.Type) -> Bool {
            var descriptor = FetchDescriptor<T>()
            descriptor.fetchLimit = 1
            return ((try? context.fetchCount(descriptor)) ?? 0) > 0
        }
        return any(Transaction.self) || any(Budget.self) || any(FixedCost.self) || any(SavingsGoal.self)
    }

    /// True while the sync has to wait for the answer. Opens the question the
    /// first time it is needed.
    static func holdsSync(
        user: UUID,
        context: ModelContext,
        defaults: UserDefaults = .standard,
        hasSyncMemory: Bool? = nil,
        otherAccountSynced: Bool? = nil
    ) -> Bool {
        let key = SyncFormat.key(user)
        if defaults.string(forKey: pendingKey) == key { return true }
        let remembered = hasSyncMemory
            ?? FileManager.default.fileExists(atPath: SyncStateStore(user: user).url.path)
        guard isNeeded(
            switched: defaults.bool(forKey: SwitchStage.completedKey),
            otherAccountSynced: otherAccountSynced ?? Self.otherAccountSynced(besides: user),
            hasSyncMemory: remembered,
            hasLocalData: hasLocalData(context)
        ) else { return false }
        defaults.set(key, forKey: pendingKey)
        return true
    }

    static func isPending(for user: UUID?, defaults: UserDefaults = .standard) -> Bool {
        guard let user else { return false }
        return defaults.string(forKey: pendingKey) == SyncFormat.key(user)
    }

    /// The data of this device goes into the account.
    static func keepData(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: pendingKey)
    }

    /// The device starts empty and takes what the account holds.
    static func resetDevice(_ context: ModelContext, defaults: UserDefaults = .standard) throws {
        // Fetch everything first, so a failed fetch deletes nothing.
        let contributions = try context.fetch(FetchDescriptor<SavingsContribution>())
        let transactions = try context.fetch(FetchDescriptor<Transaction>())
        let goals = try context.fetch(FetchDescriptor<SavingsGoal>())
        let fixedCosts = try context.fetch(FetchDescriptor<FixedCost>())
        let budgets = try context.fetch(FetchDescriptor<Budget>())
        let allocations = try context.fetch(FetchDescriptor<BudgetGroupMonthlyAllocation>())
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>())
        contributions.forEach(context.delete)
        transactions.forEach(context.delete)
        goals.forEach(context.delete)
        fixedCosts.forEach(context.delete)
        budgets.forEach(context.delete)
        allocations.forEach(context.delete)
        groups.forEach(context.delete)
        try context.save()
        defaults.removeObject(forKey: pendingKey)
    }
}
#endif
