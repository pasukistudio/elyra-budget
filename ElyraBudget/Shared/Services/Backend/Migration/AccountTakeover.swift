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
    ///
    /// Also needed for an account this device knows when the areas here are
    /// those of another account (`hasForeignAreas`): after "Daten übernehmen"
    /// into account B the areas carry B's IDs, so coming back to A would write
    /// them into the wrong account and never fetch A's own.
    static func isNeeded(
        switched: Bool,
        otherAccountSynced: Bool,
        hasSyncMemory: Bool,
        hasLocalData: Bool,
        hasForeignAreas: Bool = false
    ) -> Bool {
        switched && otherAccountSynced && hasLocalData && (!hasSyncMemory || hasForeignAreas)
    }

    /// Areas on this device that an earlier account synced and this one does
    /// not know.
    static func foreignAreas(local: Set<UUID>, others: Set<UUID>, own: Set<UUID>) -> Set<UUID> {
        local.intersection(others).subtracting(own)
    }

    static func localAreaIDs(_ context: ModelContext) -> Set<UUID> {
        Set(((try? context.fetch(FetchDescriptor<BudgetGroup>())) ?? []).map(\.id))
    }

    /// The sync memory of an account without the areas that are no longer on
    /// this device. Such an area is fetched again from the account; without
    /// this the sync takes its absence for a deliberate removal.
    static func forgetting(_ state: SyncState, missingFrom local: Set<UUID>) -> SyncState {
        var result = state
        for key in state.households.keys where !local.contains(UUID(uuidString: key) ?? UUID()) {
            result.households[key] = nil
        }
        return result
    }

    /// Writes the memory of `user` without the areas that are not on this device.
    static func forgetMissingAreas(of user: UUID, in context: ModelContext) throws {
        let store = SyncStateStore(user: user)
        guard FileManager.default.fileExists(atPath: store.url.path) else { return }
        let state = store.load()
        let trimmed = forgetting(state, missingFrom: localAreaIDs(context))
        if trimmed.households.count != state.households.count { try store.save(trimmed) }
    }

    /// Whether the areas here belong to another account than `user`.
    static func hasForeignAreas(besides user: UUID, context: ModelContext) -> Bool {
        let own = Set(SyncStateStore(user: user).load().households.keys.compactMap(UUID.init(uuidString:)))
        return !foreignAreas(
            local: localAreaIDs(context),
            others: otherAccountsHouseholds(besides: user),
            own: own
        ).isEmpty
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
        otherAccountSynced: Bool? = nil,
        hasForeignAreas: Bool? = nil
    ) -> Bool {
        let key = SyncFormat.key(user)
        if defaults.string(forKey: pendingKey) == key { return true }
        let remembered = hasSyncMemory
            ?? FileManager.default.fileExists(atPath: SyncStateStore(user: user).url.path)
        guard isNeeded(
            switched: defaults.bool(forKey: SwitchStage.completedKey),
            otherAccountSynced: otherAccountSynced ?? Self.otherAccountSynced(besides: user),
            hasSyncMemory: remembered,
            hasLocalData: hasLocalData(context),
            hasForeignAreas: hasForeignAreas ?? Self.hasForeignAreas(besides: user, context: context)
        ) else { return false }
        defaults.set(key, forKey: pendingKey)
        return true
    }

    static func isPending(for user: UUID?, defaults: UserDefaults = .standard) -> Bool {
        guard let user else { return false }
        return defaults.string(forKey: pendingKey) == SyncFormat.key(user)
    }

    /// The data of this device goes into the account. Areas that still belong
    /// to the earlier account (`foreign`) are copied under new IDs first: the
    /// server keeps their IDs for that account, so with the old IDs nothing
    /// would arrive.
    ///
    /// `rememberAccount` writes the sync memory of the new account. Without it
    /// the next sync would take the account for new again and ask once more.
    static func keepData(
        _ context: ModelContext,
        user: UUID,
        foreign: Set<UUID>,
        knownAreas: Set<UUID>? = nil,
        defaults: UserDefaults = .standard,
        origins: CopyOrigins = .standard,
        rememberAccount: () throws -> Void
    ) throws {
        // Coming back to an account that already holds the original of an
        // area: the copy takes its IDs again, so both merge instead of
        // standing side by side.
        let known = knownAreas
            ?? Set(SyncStateStore(user: user).load().households.keys.compactMap(UUID.init(uuidString:)))
        let restored = try AccountCopy.restore(
            foreign, for: user, known: known, in: context, defaults: defaults, origins: origins
        )
        try AccountCopy.renew(foreign.subtracting(restored), for: user, in: context, defaults: defaults, origins: origins)
        try rememberAccount()
        // An account the device knew: its own areas are not here any more (they
        // were copied away earlier) and come back with the next sync.
        try forgetMissingAreas(of: user, in: context)
        defaults.removeObject(forKey: pendingKey)
    }

    /// Writes an empty sync memory for `user` if there is none yet.
    static func rememberAccount(_ user: UUID) throws {
        let store = SyncStateStore(user: user)
        guard !FileManager.default.fileExists(atPath: store.url.path) else { return }
        try store.save(SyncState())
    }

    /// Areas the earlier accounts of this device synced. Read from their sync
    /// memory, which stays when signing out.
    static func otherAccountsHouseholds(besides user: UUID) -> Set<UUID> {
        let own = SyncStateStore(user: user).url
        let folder = own.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var result = Set<UUID>()
        for file in files where file.hasPrefix("sync-state-") && file.hasSuffix(".json") && file != own.lastPathComponent {
            guard let data = try? Data(contentsOf: folder.appending(path: file)),
                  let state = try? JSONDecoder().decode(SyncState.self, from: data) else { continue }
            result.formUnion(state.households.keys.compactMap(UUID.init(uuidString:)))
        }
        return result
    }

    /// A copy of everything on this device, written before it is removed.
    @discardableResult
    static func backUp(_ context: ModelContext, to directory: URL, now: Date = .now) throws -> URL {
        try context.save()
        let data = try ElyraBudgetBackupService.exportData(from: context)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let url = directory.appending(path: "ElyraBudget-vor-Zuruecksetzen-\(stamp).json")
        try data.write(to: url, options: .atomic)
        pruneBackups(in: directory, keeping: backupsKept)
        return url
    }

    /// Backups before a reset or a switch that are kept; older ones go.
    static let backupsKept = 5
    private static let backupPrefixes = ["ElyraBudget-vor-Zuruecksetzen-", "ElyraBudget-vor-Umstellung-"]

    /// Deletes the oldest backups beyond `count`, separately for each kind, so
    /// resets never push out the backup made before the switch. Only files
    /// with the app's own names are touched. The names carry the time, so the
    /// order of the names is the order in time.
    static func pruneBackups(in directory: URL, keeping count: Int) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for prefix in backupPrefixes {
            let backups = names
                .filter { $0.hasSuffix(".json") && $0.hasPrefix(prefix) }
                .sorted { stamp($0) > stamp($1) }
            for name in backups.dropFirst(max(count, 1)) {
                try? FileManager.default.removeItem(at: directory.appending(path: name))
            }
        }
    }

    private static func stamp(_ name: String) -> String {
        for prefix in backupPrefixes where name.hasPrefix(prefix) {
            return String(name.dropFirst(prefix.count))
        }
        return name
    }

    /// The device starts empty and takes what the account holds. A backup is
    /// written first; without it nothing is removed.
    static func resetDevice(
        _ context: ModelContext,
        backupDirectory: URL,
        user: UUID? = nil,
        defaults: UserDefaults = .standard
    ) throws {
        try backUp(context, to: backupDirectory)
        try resetDevice(context, defaults: defaults)
        // Whatever this account synced before is fetched again.
        if let user { try forgetMissingAreas(of: user, in: context) }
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

/// An invitation link from the iCloud time, opened after the switch.
enum OldICloudInvitation {
    static let declined = Notification.Name("elyraBudget.oldICloudInvitationDeclined")
    static let hint = "Diese Einladung stammt aus der Zeit mit iCloud. Du nutzt jetzt dein Konto, deshalb wird sie nicht angenommen. Bitte die andere Person um einen Einladungscode und tritt unter Konto > Bereich beitreten bei."

    static func accepts(iCloudEnded: Bool) -> Bool { !iCloudEnded }
}

/// Which entries on this device are copies of which, per account: written when
/// an area is copied into an account ("Daten übernehmen"). It lets the copy
/// take its old IDs again when the device comes back to the account that holds
/// the original.
struct CopyOrigins {
    let url: URL

    static var standard: CopyOrigins {
        CopyOrigins(url: URL.applicationSupportDirectory.appending(path: "account-copies.json"))
    }

    /// "<account>|<original>" to the copy's ID.
    func load() -> [String: UUID] {
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode([String: UUID].self, from: data) else { return [:] }
        return stored
    }

    func record(_ copies: [UUID: UUID], account: UUID) throws {
        guard !copies.isEmpty else { return }
        var stored = load()
        for (original, copy) in copies where original != copy {
            stored["\(SyncFormat.key(account))|\(SyncFormat.key(original))"] = copy
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(stored).write(to: url, options: .atomic)
    }

    /// Copy to original, for every account.
    func originals() -> [UUID: UUID] {
        var result: [UUID: UUID] = [:]
        for (key, copy) in load() {
            guard let original = key.split(separator: "|").last, let id = UUID(uuidString: String(original)) else { continue }
            result[copy] = id
        }
        return result
    }
}

/// Gives the areas of an earlier account new IDs on this device, so they can be
/// uploaded into another account as a copy. The new IDs follow from the old
/// ones and the account, so an interrupted run gives the same result when it
/// is repeated. Bookings whose ID is derived from a fixed cost or savings goal
/// are derived again from the new ID, as the schedulers would do.
@MainActor
enum AccountCopy {
    private static func entries(of groups: [BudgetGroup]) -> (transactions: [Transaction], contributions: [SavingsContribution]) {
        var transactions: [Transaction] = []
        var contributions: [SavingsContribution] = []
        for group in groups {
            for goal in group.savingsGoals ?? [] { contributions += goal.contributions ?? [] }
            transactions += group.transactions ?? []
        }
        return (transactions, contributions)
    }

    /// The areas come back under the IDs they had before they were copied into
    /// another account, where `user` already holds that original (`known`).
    /// Returns the areas (by their current ID) that were taken back; the rest
    /// still has to be copied.
    @discardableResult
    static func restore(
        _ households: Set<UUID>,
        for user: UUID,
        known: Set<UUID>,
        in context: ModelContext,
        defaults: UserDefaults = .standard,
        origins: CopyOrigins = .standard
    ) throws -> Set<UUID> {
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>()).filter { households.contains($0.id) }
        guard !groups.isEmpty else { return [] }
        let stored = origins.load()
        let back = origins.originals()
        let account = SyncFormat.key(user)

        var restored = Set<UUID>()
        var map: [UUID: UUID] = [:]
        for group in groups {
            // Back to an original this account holds: possibly through several copies.
            var steps = 0
            var current = group.id
            while !known.contains(current), let original = back[current], steps < 8 {
                current = original
                steps += 1
            }
            let direction: (UUID) -> UUID
            if known.contains(current), steps > 0 {
                direction = { id in
                    var value = id
                    for _ in 0..<steps { value = back[value] ?? value }
                    return value
                }
            } else if let copy = stored["\(account)|\(SyncFormat.key(group.id))"], known.contains(copy) {
                // Forward: this account's own copy of the area is the one it holds.
                direction = { id in stored["\(account)|\(SyncFormat.key(id))"] ?? id }
            } else {
                continue
            }
            restored.insert(group.id)
            map[group.id] = direction(group.id)
            for budget in group.budgets ?? [] { map[budget.id] = direction(budget.id) }
            for cost in group.fixedCosts ?? [] { map[cost.id] = direction(cost.id) }
            for goal in group.savingsGoals ?? [] { map[goal.id] = direction(goal.id) }
            for item in group.transactions ?? [] { map[item.id] = direction(item.id) }
            for goal in group.savingsGoals ?? [] {
                for item in goal.contributions ?? [] { map[item.id] = direction(item.id) }
            }
        }
        guard !restored.isEmpty else { return [] }
        let chosen = groups.filter { restored.contains($0.id) }
        let (transactions, contributions) = entries(of: chosen)
        try apply(map, groups: chosen, transactions: transactions, contributions: contributions, in: context, defaults: defaults)
        return restored
    }

    static func renew(
        _ households: Set<UUID>,
        for user: UUID,
        in context: ModelContext,
        defaults: UserDefaults = .standard,
        origins: CopyOrigins = .standard
    ) throws {
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>()).filter { households.contains($0.id) }
        guard !groups.isEmpty else { return }
        let account = SyncFormat.key(user)
        func fresh(_ id: UUID) -> UUID {
            DeterministicID.uuid(for: "account-copy|\(account)|\(SyncFormat.key(id))")
        }

        var map: [UUID: UUID] = [:]
        let (transactions, contributions) = entries(of: groups)
        for group in groups {
            map[group.id] = fresh(group.id)
            for budget in group.budgets ?? [] { map[budget.id] = fresh(budget.id) }
            for cost in group.fixedCosts ?? [] { map[cost.id] = fresh(cost.id) }
            for goal in group.savingsGoals ?? [] { map[goal.id] = fresh(goal.id) }
        }

        // Derived IDs first, so they win over the plain copy.
        var derived: [UUID: UUID] = [:]
        for item in transactions {
            if let cost = item.fixedCostID, let newCost = map[cost], let day = item.fixedCostOccurrenceDate {
                let old = FixedCostScheduler.marker(for: cost, date: day)
                let new = FixedCostScheduler.marker(for: newCost, date: day)
                if item.id == DeterministicID.uuid(for: "fixedcost-booking|" + old) {
                    derived[item.id] = DeterministicID.uuid(for: "fixedcost-booking|" + new)
                }
                if let redemption = item.savingsContributionID,
                   redemption == DeterministicID.uuid(for: "fixedcost-redemption|" + old) {
                    derived[redemption] = DeterministicID.uuid(for: "fixedcost-redemption|" + new)
                }
            }
            if let goal = item.savingsGoalID, let newGoal = map[goal], let day = item.savingsGoalOccurrenceDate {
                let old = SavingsGoalScheduler.marker(for: goal, date: day)
                let new = SavingsGoalScheduler.marker(for: newGoal, date: day)
                if item.id == DeterministicID.uuid(for: "savings-booking|" + old) {
                    derived[item.id] = DeterministicID.uuid(for: "savings-booking|" + new)
                }
                if let contribution = item.savingsContributionID,
                   contribution == DeterministicID.uuid(for: "savings-contribution|" + old) {
                    derived[contribution] = DeterministicID.uuid(for: "savings-contribution|" + new)
                }
            }
        }
        for item in transactions { map[item.id] = derived[item.id] ?? fresh(item.id) }
        for item in contributions { map[item.id] = derived[item.id] ?? fresh(item.id) }

        // Written first: an interrupted run still knows what the copies are.
        try origins.record(map, account: user)
        try apply(map, groups: groups, transactions: transactions, contributions: contributions, in: context, defaults: defaults)
    }

    /// Changes the IDs by `map` and the references to them.
    private static func apply(
        _ map: [UUID: UUID],
        groups: [BudgetGroup],
        transactions: [Transaction],
        contributions: [SavingsContribution],
        in context: ModelContext,
        defaults: UserDefaults
    ) throws {
        func renewed(_ id: UUID?) -> UUID? { id.map { map[$0] ?? $0 } }

        // References by ID, on every entry: a booking elsewhere may point here.
        for item in try context.fetch(FetchDescriptor<Transaction>()) {
            item.fixedCostID = renewed(item.fixedCostID)
            item.savingsGoalID = renewed(item.savingsGoalID)
            item.savingsContributionID = renewed(item.savingsContributionID)
            item.roundUpSavingsContributionID = renewed(item.roundUpSavingsContributionID)
        }
        for item in try context.fetch(FetchDescriptor<SavingsContribution>()) {
            item.transactionID = renewed(item.transactionID)
        }
        for group in try context.fetch(FetchDescriptor<BudgetGroup>()) {
            group.roundUpReserveID = renewed(group.roundUpReserveID)
        }

        // The IDs themselves.
        for group in groups {
            for budget in group.budgets ?? [] { budget.id = map[budget.id] ?? budget.id }
            for cost in group.fixedCosts ?? [] { cost.id = map[cost.id] ?? cost.id }
            for goal in group.savingsGoals ?? [] { goal.id = map[goal.id] ?? goal.id }
        }
        for item in transactions { item.id = map[item.id] ?? item.id }
        for item in contributions { item.id = map[item.id] ?? item.id }
        let selectionKey = "elyraBudget.selectedBudgetGroupID"
        for group in groups {
            let new = map[group.id] ?? group.id
            if defaults.string(forKey: selectionKey) == group.id.uuidString {
                defaults.set(new.uuidString, forKey: selectionKey)
            }
            group.id = new
        }
        try context.save()
    }
}
#endif
