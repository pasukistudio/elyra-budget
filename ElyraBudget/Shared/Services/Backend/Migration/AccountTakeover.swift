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

    /// Throws instead of answering "none": an unreadable store is not an empty one.
    static func localAreaIDs(_ context: ModelContext) throws -> Set<UUID> {
        Set(try context.fetch(FetchDescriptor<BudgetGroup>()).map(\.id))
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
    static func forgetMissingAreas(of user: UUID, in context: ModelContext, local: Set<UUID>? = nil) throws {
        let store = SyncStateStore(user: user)
        guard FileManager.default.fileExists(atPath: store.url.path) else { return }
        let state = store.load()
        let trimmed = forgetting(state, missingFrom: try local ?? localAreaIDs(context))
        if trimmed.households.count != state.households.count { try store.save(trimmed) }
    }

    /// Marks, in the memories of the other accounts, the areas that are not on
    /// this device any more after a switch. Without the mark their sync takes
    /// the absence for a removal and never fetches them again. The memory
    /// itself stays: it still tells whose areas these are.
    static func noteRemoved(besides user: UUID, local: Set<UUID>) throws {
        for store in SyncStateStore.all() where store.url != SyncStateStore(user: user).url {
            var state = store.load()
            var changed = false
            for key in state.households.keys where !local.contains(UUID(uuidString: key) ?? UUID()) {
                state.households[key]?.removedHere = true
                changed = true
            }
            if changed { try store.save(state) }
        }
    }

    /// Whether the areas here belong to another account than `user`.
    static func hasForeignAreas(besides user: UUID, context: ModelContext) throws -> Bool {
        let own = Set(SyncStateStore(user: user).load().households.keys.compactMap(UUID.init(uuidString:)))
        return !foreignAreas(
            local: try localAreaIDs(context),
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

    static func hasLocalData(_ context: ModelContext) throws -> Bool {
        func any<T: PersistentModel>(_ type: T.Type) throws -> Bool {
            var descriptor = FetchDescriptor<T>()
            descriptor.fetchLimit = 1
            return try context.fetchCount(descriptor) > 0
        }
        return try any(Transaction.self) || any(Budget.self) || any(FixedCost.self) || any(SavingsGoal.self)
    }

    /// True while the sync has to wait for the answer. Opens the question the
    /// first time it is needed.
    static func holdsSync(
        user: UUID,
        context: ModelContext,
        defaults: UserDefaults = .standard,
        hasSyncMemory: Bool? = nil,
        otherAccountSynced: Bool? = nil,
        hasForeignAreas: Bool? = nil,
        readLocalData: ((ModelContext) throws -> Bool)? = nil
    ) throws -> Bool {
        let key = SyncFormat.key(user)
        if defaults.string(forKey: pendingKey) == key { return true }
        let remembered = hasSyncMemory
            ?? FileManager.default.fileExists(atPath: SyncStateStore(user: user).url.path)
        let foreign = try hasForeignAreas ?? Self.hasForeignAreas(besides: user, context: context)
        guard isNeeded(
            switched: defaults.bool(forKey: AccountState.completedKey),
            otherAccountSynced: otherAccountSynced ?? Self.otherAccountSynced(besides: user),
            hasSyncMemory: remembered,
            hasLocalData: try readLocalData?(context) ?? Self.hasLocalData(context),
            hasForeignAreas: foreign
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
    ///
    /// Coming back to an account, `memory` (what this device last synced with
    /// it) tells which entries it already holds: their copies take its IDs
    /// again, so both merge instead of standing side by side.
    ///
    /// Areas the next sync takes from the account first (see
    /// `AccountCopy.renew`) are marked `detached` there. The entry stays, so
    /// switching on before that sync still knows whose areas these are.
    ///
    /// `shared` are the account's areas with further members. There the
    /// account's rows count: what was changed or deleted in the copy is
    /// dropped, only what was added goes up.
    static func keepData(
        _ context: ModelContext,
        user: UUID,
        foreign: Set<UUID>,
        knownAreas: Set<UUID>? = nil,
        shared: Set<UUID> = [],
        memory: SyncState? = nil,
        saveMemory: ((SyncState) throws -> Void)? = nil,
        defaults: UserDefaults = .standard,
        origins: CopyOrigins = .standard,
        rememberAccount: () throws -> Void
    ) throws {
        var memory = memory ?? SyncStateStore(user: user).load()
        let known = knownAreas
            ?? Set(memory.households.keys.compactMap(UUID.init(uuidString:)))
        var held: [UUID: Set<UUID>] = [:]
        for area in known {
            let rows = memory.households[SyncFormat.key(area)]?.fingerprints.keys ?? [:].keys
            held[area] = Set(rows.compactMap { $0.split(separator: "/").last.flatMap { UUID(uuidString: String($0)) } })
        }
        // Marked before the IDs change: after an interruption the areas are no
        // longer foreign, and the mark could not be worked out again.
        var restarted = Set<UUID>()
        try AccountCopy.renew(
            foreign, for: user, held: held, shared: shared, in: context, defaults: defaults, origins: origins
        ) { restart in
            guard !restart.isEmpty else { return }
            restarted = restart
            for area in restart {
                let key = SyncFormat.key(area)
                memory.households[key, default: SyncState.Household()].detached = true
                // From an earlier switch; it no longer fits.
                memory.households[key]?.switched = nil
                memory.households[key]?.switchedReceipts = nil
            }
            try (saveMemory ?? SyncStateStore(user: user).save)(memory)
        }
        if !restarted.isEmpty {
            try noteSwitched(restarted, in: context, memory: &memory)
            try (saveMemory ?? SyncStateStore(user: user).save)(memory)
        }
        try rememberAccount()
        // An account the device knew: its own areas are not here any more (they
        // were copied away earlier) and come back with the next sync.
        try forgetMissingAreas(of: user, in: context)
        try noteRemoved(besides: user, local: try localAreaIDs(context))
        defaults.removeObject(forKey: pendingKey)
    }

    /// Keeps, for the areas the next sync takes from the account first, how
    /// the account's rows look on this device now. After an interruption
    /// before this, the account's rows simply count, as without it.
    private static func noteSwitched(
        _ areas: Set<UUID>, in context: ModelContext, memory: inout SyncState
    ) throws {
        let mapping = SyncMapping(context: context)
        for group in try mapping.groups() where areas.contains(group.id) {
            let key = SyncFormat.key(group.id)
            guard let synced = memory.households[key] else { continue }
            var rows: [String: String] = [:]
            var receipts: [String: String] = [:]
            for (table, current) in mapping.rows(for: group) {
                for (rowKey, row) in current where synced.fingerprints["\(table.rawValue)/\(rowKey)"] != nil {
                    rows["\(table.rawValue)/\(rowKey)"] = SyncEngine.fingerprint(row)
                    if table == .transactions, let path = row.string(SyncReceipt.column),
                       synced.receipts?[rowKey] == path {
                        receipts[rowKey] = path
                    }
                }
            }
            memory.households[key]?.switched = rows
            memory.households[key]?.switchedReceipts = receipts
        }
    }

    /// Writes an empty sync memory for `user` if there is none yet.
    static func rememberAccount(_ user: UUID) throws {
        let store = SyncStateStore(user: user)
        guard !FileManager.default.fileExists(atPath: store.url.path) else { return }
        try store.save(SyncState())
    }

    /// Areas the earlier accounts of this device synced.
    static func otherAccountsHouseholds(besides user: UUID) -> Set<UUID> {
        Set(otherAccountStates(besides: user).flatMap(\.households.keys).compactMap(UUID.init(uuidString:)))
    }

    /// The sync memory of the earlier accounts, which stays when signing out.
    static func otherAccountStates(besides user: UUID) -> [SyncState] {
        let own = SyncStateStore(user: user).url
        let folder = own.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.compactMap { file in
            guard file.hasPrefix("sync-state-"), file.hasSuffix(".json"), file != own.lastPathComponent,
                  let data = try? Data(contentsOf: folder.appending(path: file)) else { return nil }
            return try? JSONDecoder().decode(SyncState.self, from: data)
        }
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
    /// written first; without it nothing is removed. Returns the backup file,
    /// so the person can keep it somewhere of their own.
    @discardableResult
    static func resetDevice(
        _ context: ModelContext,
        backupDirectory: URL,
        user: UUID? = nil,
        defaults: UserDefaults = .standard
    ) throws -> URL {
        let backup = try backUp(context, to: backupDirectory)
        try resetDevice(context, defaults: defaults)
        // Whatever this account synced before is fetched again.
        // Nothing is left here, so nothing needs to be read for that.
        if let user {
            try forgetMissingAreas(of: user, in: context, local: [])
            try noteRemoved(besides: user, local: [])
        }
        return backup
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

/// Which entries on this device are copies of which, per account: written when
/// an area is copied into an account ("Daten übernehmen"). It lets the copy
/// take its old IDs again when the device comes back to the account that holds
/// the original.
nonisolated struct CopyOrigins {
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

    /// What each ID was copied from or to. Built once, an area may hold
    /// thousands of entries.
    func links(_ stored: [String: UUID]) -> [UUID: Set<UUID>] {
        var result: [UUID: Set<UUID>] = [:]
        for (key, copy) in stored {
            guard let original = Self.original(of: key) else { continue }
            result[original, default: []].insert(copy)
            result[copy, default: []].insert(original)
        }
        return result
    }

    /// Every ID one entry has had on this device: itself, what it was copied
    /// from and its copies.
    func family(of id: UUID, in links: [UUID: Set<UUID>]) -> Set<UUID> {
        var result: Set<UUID> = [id]
        var open = [id]
        while let next = open.popLast() {
            for other in links[next] ?? [] where result.insert(other).inserted { open.append(other) }
        }
        return result
    }

    /// Whether an area of this family was joined with an account's own
    /// "Persönlich" (`SyncEngine.adoptAccountPersonal`): such a link is not
    /// the ID a plain copy gets.
    @MainActor func wasAdopted(_ family: Set<UUID>, in stored: [String: UUID]) -> Bool {
        stored.contains { key, copy in
            guard family.contains(copy), let original = Self.original(of: key),
                  let account = key.split(separator: "|").first else { return false }
            return copy != Self.copyID(of: original, account: String(account))
        }
    }

    @MainActor static func copyID(of id: UUID, account: String) -> UUID {
        DeterministicID.uuid(for: "account-copy|\(account)|\(SyncFormat.key(id))")
    }

    private static func original(of key: String) -> UUID? {
        key.split(separator: "|").last.flatMap { UUID(uuidString: String($0)) }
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

    /// Gives the areas the IDs they are uploaded with. What the account
    /// already holds (`held`: its areas and the entries in them, by ID) takes
    /// that ID again; everything else gets a new one, also what was added in
    /// the other account, whose ID the server keeps for that one.
    ///
    /// `restart` gets, before anything changes, the areas the sync takes from
    /// the account first: those with further members (`shared`), whose data a
    /// copy must not change or delete, and those that went through an account's
    /// own "Persönlich", which may carry that other area's settings.
    static func renew(
        _ households: Set<UUID>,
        for user: UUID,
        held: [UUID: Set<UUID>] = [:],
        shared: Set<UUID> = [],
        in context: ModelContext,
        defaults: UserDefaults = .standard,
        origins: CopyOrigins = .standard,
        restart: (Set<UUID>) throws -> Void = { _ in }
    ) throws {
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>()).filter { households.contains($0.id) }
        guard !groups.isEmpty else { return }
        let account = SyncFormat.key(user)
        let stored = origins.load()
        let links = origins.links(stored)
        func fresh(_ id: UUID) -> UUID { CopyOrigins.copyID(of: id, account: account) }

        var map: [UUID: UUID] = [:]
        var reused = Set<UUID>()
        var restarting = Set<UUID>()
        let (transactions, contributions) = entries(of: groups)
        // The ID the account holds this entry under, given out only once.
        func existing(_ id: UUID, among rows: Set<UUID>) -> UUID? {
            guard !rows.isEmpty else { return nil }
            let match = origins.family(of: id, in: links)
                .filter { rows.contains($0) && !reused.contains($0) }
                .min { $0.uuidString < $1.uuidString }
            if let match { reused.insert(match) }
            return match
        }
        var rowsByGroup: [UUID: Set<UUID>] = [:]
        for group in groups {
            let family = origins.family(of: group.id, in: links)
            let area = existing(group.id, among: Set(held.keys))
            let rows = area.flatMap { held[$0] } ?? []
            rowsByGroup[group.id] = rows
            map[group.id] = area ?? fresh(group.id)
            if let area, shared.contains(area) || origins.wasAdopted(family, in: stored) { restarting.insert(area) }
            for budget in group.budgets ?? [] { map[budget.id] = existing(budget.id, among: rows) ?? fresh(budget.id) }
            for cost in group.fixedCosts ?? [] { map[cost.id] = existing(cost.id, among: rows) ?? fresh(cost.id) }
            for goal in group.savingsGoals ?? [] { map[goal.id] = existing(goal.id, among: rows) ?? fresh(goal.id) }
        }

        // Derived IDs first, so they win over the plain copy.
        let derived = derivedIDs(transactions) { id in map[id].map { ([id], $0) } }
        for group in groups {
            let rows = rowsByGroup[group.id] ?? []
            let own = entries(of: [group])
            for item in own.transactions {
                map[item.id] = existing(item.id, among: rows) ?? derived[item.id] ?? fresh(item.id)
            }
            for item in own.contributions {
                map[item.id] = existing(item.id, among: rows) ?? derived[item.id] ?? fresh(item.id)
            }
        }

        // Written first: an interrupted run still knows what the copies are.
        // IDs taken back from the account are known already.
        try origins.record(map.filter { !reused.contains($0.value) }, account: user)
        try restart(restarting)
        // A receipt added or replaced in the copy would go up with the next
        // sync; the account's own one comes back from there. One too large to
        // ever be sent stays.
        for group in groups where shared.contains(map[group.id] ?? group.id) {
            for item in group.transactions ?? [] where reused.contains(map[item.id] ?? item.id) {
                guard let data = item.receiptData, SyncReceipt.prepared(data).count <= SyncReceipt.sizeLimit else { continue }
                item.receiptData = nil
                item.receiptFilename = nil
                item.receiptRecordName = nil
            }
        }
        try apply(map, groups: groups, transactions: transactions, contributions: contributions, in: context, defaults: defaults)
    }

    /// New IDs for bookings and contributions whose ID follows from a fixed
    /// cost or savings goal and the day. `renamed` gives, for the ID such an
    /// entry points to, the IDs it may have been derived from and the one to
    /// derive it from now.
    static func derivedIDs(
        _ transactions: [Transaction],
        renamed: (UUID) -> (old: Set<UUID>, new: UUID)?
    ) -> [UUID: UUID] {
        var result: [UUID: UUID] = [:]
        func note(_ id: UUID?, kind: String, old: String, new: String) {
            guard let id, id == DeterministicID.uuid(for: kind + old) else { return }
            result[id] = DeterministicID.uuid(for: kind + new)
        }
        for item in transactions {
            if let cost = item.fixedCostID, let day = item.fixedCostOccurrenceDate, let names = renamed(cost) {
                let new = FixedCostScheduler.marker(for: names.new, date: day)
                for old in names.old.flatMap({ markers(for: $0, date: day) }) {
                    note(item.id, kind: "fixedcost-booking|", old: old, new: new)
                    note(item.savingsContributionID, kind: "fixedcost-redemption|", old: old, new: new)
                }
            }
            if let goal = item.savingsGoalID, let day = item.savingsGoalOccurrenceDate, let names = renamed(goal) {
                let new = SavingsGoalScheduler.marker(for: names.new, date: day)
                for old in names.old.flatMap({ markers(for: $0, date: day) }) {
                    note(item.id, kind: "savings-booking|", old: old, new: new)
                    note(item.savingsContributionID, kind: "savings-contribution|", old: old, new: new)
                }
            }
        }
        return result
    }

    /// What a derived ID may have been made from: the marker, and the one
    /// earlier versions wrote on a device with another calendar.
    private static func markers(for id: UUID, date: Date) -> Set<String> {
        let calendar = Calendar.autoupdatingCurrent
        return [
            OccurrenceDay.marker(id: id, date: date, calendar: calendar),
            OccurrenceDay.legacyMarker(id: id, date: date, calendar: calendar),
        ]
    }

    /// Changes the IDs by `map` and the references to them.
    static func apply(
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

        // What the watch may still name: areas and budgets.
        let watched = groups.flatMap { [$0.id] + ($0.budgets ?? []).map(\.id) }
        RenamedIDs(defaults: defaults).record(
            Dictionary(watched.compactMap { id in map[id].map { (id, $0) } }, uniquingKeysWith: { _, last in last })
        )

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
