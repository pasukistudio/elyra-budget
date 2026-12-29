import CryptoKit
import Foundation
import SwiftData

/// What the engine needs from a server.
@MainActor
protocol SyncBackend {
    /// Households the signed-in account is a member of.
    func householdIDs() async throws -> [UUID]
    /// Those of them with further members.
    func sharedHouseholdIDs() async throws -> Set<UUID>
    /// Current change number of a household.
    func sequence(of household: UUID) async throws -> Int
    /// Rows with `after < change_seq <= upTo`, including deleted ones.
    func rows(_ table: SyncTable, household: UUID, after: Int, upTo: Int) async throws -> [SyncRow]
    func createHousehold(_ row: SyncRow) async throws
    func upsert(_ rows: [SyncRow], into table: SyncTable) async throws
    func markDeleted(_ ids: [String], in table: SyncTable) async throws
    func uploadReceipt(_ data: Data, path: String) async throws
    /// Nil if the server has no such file.
    func downloadReceipt(path: String) async throws -> Data?
    func deleteReceipts(_ paths: [String]) async throws
    /// The signed-in account's own row, if it has one.
    func accountRow(_ table: AccountSettingsTable) async throws -> SyncRow?
    /// Writes these columns of that row.
    func saveAccountRow(_ values: SyncRow, in table: AccountSettingsTable) async throws
    /// Server time of the last change (`updated_at`) of these rows, by row key.
    /// Rows the server does not have are missing from the result.
    func versions(of ids: [String], in table: SyncTable) async throws -> [String: String]
    /// The signed-in account's own choices of sorting and archiving, one row
    /// per area (`household_id`, `sort_order`, `is_archived`). Nil if the server
    /// has no place for them yet.
    func areaPrefs() async throws -> [SyncRow]?
    /// Writes the account's own rows; false if the server has no place for them yet.
    func saveAreaPrefs(_ rows: [SyncRow]) async throws -> Bool
    /// Nil if the account is no member of the area.
    func sharingStatus(of household: UUID) async throws -> SharingStatus?
    /// The currency of each area by household key. Nil if the server has no
    /// column for it yet.
    func areaCurrencies() async throws -> [String: String]?
    /// Writes the currency of an area; only its owner may.
    func saveAreaCurrency(_ code: String, household: UUID) async throws -> AreaCurrencyWrite
    /// `id`, `spending_limit` and `limit_history` of the budgets of the
    /// account's areas. Nil if the server has no column for the history yet.
    func limitHistories() async throws -> [SyncRow]?
    /// Writes only that column of a budget.
    func saveLimitHistory(_ history: String, budget: String) async throws
}

/// What this device knows the server has.
struct SyncState: Codable, Equatable {
    struct Household: Codable, Equatable {
        var cursor = 0
        /// "table/rowKey" to a fingerprint of the row as last synced.
        var fingerprints: [String: String] = [:]
        /// Transaction row key to the receipt path the server has.
        var receipts: [String: String]?
        /// Paths that cannot be uploaded, so they are not tried every time.
        var unsendable: Set<String>?
        /// The account no longer has this area and the user keeps the copy.
        /// Also set after switching back to an account (`AccountTakeover`):
        /// once it is there, its rows are taken first.
        var detached: Bool?
        /// With `detached` after switching back: what the device held of the
        /// account's rows right after the switch ("table/rowKey" to
        /// fingerprint). What differs from it later was changed or deleted by
        /// the person and must not be lost to the first download.
        var switched: [String: String]?
        /// The receipts of those rows that were on the device then.
        var switchedReceipts: [String: String]?
        /// "table/rowKey" to the server's `updated_at` of the row as last seen.
        var versions: [String: String]?
        /// "table/rowKey" to when this device first noticed a local change that
        /// is not uploaded yet, for example one made offline.
        var changedAt: [String: Date]?
        /// The person confirmed that up to this many deletions may go to the
        /// server at once. Used up by the next upload.
        var allowedDeletions: Int?
        /// The installment plans were downloaded from the start. An area synced
        /// by an app without them has a cursor already past their rows.
        var hasPlans: Bool?
        /// Set once the archive dates of budgets were downloaded, for the same
        /// reason as `hasPlans`.
        var hasArchiveDates: Bool?
        /// Set after a backup import: what the backup held ("table/rowKey")
        /// and when. Of these, what the account holds as deleted comes back
        /// with the next upload.
        var imported: Set<String>?
        var importedAt: Date?
        /// The imported area became this one of the account and has not been
        /// downloaded yet. That first download keeps what `imported` names.
        var awaitsImportDownload: Bool?
        /// The area was taken off this device by a switch to another account
        /// ("Gerät zurücksetzen", "Daten übernehmen") or by importing a backup
        /// without it, not by the person removing it: it is fetched again.
        var removedHere: Bool?
    }

    var households: [String: Household] = [:]
    /// Settings of the account as last synced, by table and column.
    var account: [String: [String: String]]?
    /// Sorting and archiving of each area as last synced, by household key.
    var areaPrefs: [String: AreaPref]?
    /// The currency of each area as last synced, by household key.
    var areaCurrencies: [String: String]?
    /// The server had no column for it; not asked again before this time.
    var areaCurrencyRetry: Date?
    /// The server had no column for the limits of earlier months; not asked
    /// again before this time.
    var limitHistoryRetry: Date?
    /// The server had no place for `areaPrefs`; not asked again before this time.
    var areaPrefsRetry: Date?
    /// "table/rowKey" of entries the user chose to keep on this device only.
    var held: Set<String>?
    /// Held entries to take off this device once the transfer is verified.
    var obsolete: Set<String>?

    /// The person confirmed the deletions held back in this area.
    mutating func allowDeletions(in household: UUID, count: Int) {
        households[SyncFormat.key(household)]?.allowedDeletions = count
    }
}

/// An area this device once synced that the account no longer gives it, for
/// example after being removed from it.
struct SyncLostArea: Identifiable, Equatable {
    let id: UUID
    var name: String
}

/// An area whose upload stopped because it would delete a lot at once. The
/// person decides: the deletions were wanted, or the entries come back from
/// the account.
struct SyncHeldDeletions: Identifiable, Equatable {
    let id: UUID
    var name: String
    var count: Int
}

struct SyncReport: Equatable {
    var heldDeletions: [SyncHeldDeletions] = []
    var uploaded = 0
    var deletedRemotely = 0
    var received = 0
    /// Receipts the server does not take; they stay on this device.
    var skippedReceipts = 0
    var problems: [String] = []
    var lostAreas: [SyncLostArea] = []
    /// Local changes not uploaded because the server has a newer version.
    var supersededLocally = 0
    /// Shared areas that are paused for this account and were left as they
    /// are. Not a problem: the next sync after the pause catches up.
    var pausedAreas: [UUID: SharingStatus] = [:]
    /// Areas whose run failed or was held back, so changes made here may not
    /// have reached the server. The run as a whole still counts as done.
    var failedAreas: Set<UUID> = []
}

/// Decides whom a change made here loses against: the server's newer version.
enum SyncConflict {
    /// True if someone else changed the row on the server after this device
    /// changed it. An upload would then replace the newer whole row with an
    /// older one. Without a known earlier version nothing is held back.
    static func serverWins(base: String?, server: String?, changedAt: Date?) -> Bool {
        guard let base, let server, base != server,
              let serverDate = SyncFormat.date(fromTimestamp: server),
              let changedAt else { return false }
        // The same moment in another spelling is not a change.
        if let baseDate = SyncFormat.date(fromTimestamp: base), baseDate == serverDate { return false }
        return serverDate > changedAt
    }
}

enum SyncError: Error, LocalizedError, Equatable {
    case tooManyDeletions(household: String, count: Int)
    case householdBelongsToSomeoneElse
    /// The server does not take this file, for example because the household
    /// has used up its room for receipts.
    case receiptRefused
    /// The server did not remove any of the files it was asked to remove.
    case receiptsNotRemoved
    /// The server does not have this table yet.
    case tableMissing
    /// The server did not allow it (`42501`), with its own words. During a
    /// pause this is expected, otherwise it is an error like any other.
    case accessRefused(String)

    var errorDescription: String? {
        switch self {
        case .tooManyDeletions(let household, let count):
            return String(localized: "Abgleich von „\(household)“ angehalten: \(count) Einträge würden auf einmal gelöscht.")
        case .receiptRefused:
            return String(localized: "Der Beleg wurde nicht angenommen.")
        case .receiptsNotRemoved:
            return String(localized: "Die Belege konnten nicht entfernt werden.")
        case .tableMissing:
            return String(localized: "Der Server kennt diese Daten noch nicht.")
        case .accessRefused(let message):
            return message
        case .householdBelongsToSomeoneElse:
            return String(localized: "Dieser Bereich wurde schon von jemand anderem angelegt. Lass dir einen Einladungscode geben und tritt bei.")
        }
    }
}

/// Compares the local data with what was last synced. This catches every
/// write, including cascades and restores, without hooks in the app.
@MainActor
struct SyncEngine {
    let context: ModelContext
    let backend: any SyncBackend
    var loadState: () -> SyncState
    var saveState: (SyncState) throws -> Void
    /// The device clock; only used to tell when a local change was made.
    var now: () -> Date = { .now }
    /// The signed-in account and where copies made for accounts are noted.
    var account: UUID?
    var origins: CopyOrigins = .standard
    var renamed: RenamedIDs = .standard
    /// The sync memory of the other accounts this device has synced with.
    var otherStates: () -> [SyncState] = { [] }

    private var mapping: SyncMapping { SyncMapping(context: context) }

    /// First contact with an account: if the account already has a "Persönlich"
    /// and this device has its own, the two would live side by side. The local
    /// one takes the account's id instead, so its content joins the account's
    /// area and nothing is lost. If it is not clear (several of that name on
    /// either side), both stay as they are.
    ///
    /// `areas` are the ones looked at: all of the account, or after an imported
    /// backup those it took off the device. `willTake` runs before the ID changes.
    private func adoptAccountPersonal(
        remote: [UUID], among areas: [UUID]? = nil, willTake: (UUID) throws -> Void = { _ in }
    ) async throws {
        let all = try mapping.groups()
        let mine = BudgetGroup.personalAreas(in: all).filter { !$0.isArchived }
        guard mine.count == 1, let group = mine.first, !remote.contains(group.id) else { return }
        var candidates: [UUID] = []
        var households: [UUID: SyncRow] = [:]
        for id in areas ?? remote {
            let rows: [SyncRow]
            do {
                rows = try await backend.rows(.households, household: id, after: 0, upTo: try await backend.sequence(of: id))
            } catch {
                // A paused area is someone else's, so never the own "Persönlich".
                if await pause(behind: error, in: id) != nil { continue }
                throw error
            }
            guard let row = rows.last(where: { $0.string("id") == SyncFormat.key(id) }),
                  row.string("deleted_at") == nil,
                  row.bool("is_archived") != true,
                  BudgetGroup.isPersonalName(row.string("name") ?? "") else { continue }
            // Only an area nobody else is in can be the own one: a shared area
            // that happens to be called "Personal" belongs to its owner.
            guard let status = (try? await backend.sharingStatus(of: id)) ?? nil, !status.shared else { continue }
            candidates.append(id)
            households[id] = row
        }
        guard candidates.count == 1, let target = candidates.first else { return }
        // A copy made by "Daten übernehmen" takes another ID here: noted, so
        // the way back to the original is still known.
        if let account, origins.load().values.contains(group.id) {
            try origins.record([group.id: target], account: account)
        }
        // The device's area only has the currency of its region, never chosen
        // for the account: amounts already there say what the account uses.
        // An area with nothing in it takes the device's, as a new one would.
        if let currency = households[target]?.string(SyncMapping.currencyColumn),
           AppCurrency(rawValue: currency) != nil, currency != group.currencyRawValue,
           try await holdsAmounts(target, household: households[target]) {
            group.currencyRawValue = currency
        }
        try willTake(target)
        let former = group.id
        group.id = target
        try context.save()
        renamed.record([former: target])
    }

    /// Whether the area on the server has anything an amount was entered for,
    /// as `BudgetGroup.hasCurrencyContent` asks of a local one.
    private func holdsAmounts(_ area: UUID, household: SyncRow?) async throws -> Bool {
        if (household?.decimal("standard_monthly_budget") ?? 0) != 0 { return true }
        let upTo = try await backend.sequence(of: area)
        for table in [SyncTable.transactions, .budgets, .allocations, .fixedCosts, .savingsGoals, .installmentPlans] {
            let rows: [SyncRow]
            do {
                rows = try await backend.rows(table, household: area, after: 0, upTo: upTo)
            } catch SyncError.tableMissing where table == .installmentPlans {
                continue
            }
            let live = rows.filter { $0.string("deleted_at") == nil }
            // A budget without a limit holds no amount, nor does a month set to zero.
            let holds = switch table {
            case .budgets: live.contains { ($0.decimal("spending_limit") ?? 0) != 0 }
            case .allocations: live.contains { ($0.decimal("amount") ?? 0) != 0 }
            default: !live.isEmpty
            }
            if holds { return true }
        }
        return false
    }

    /// A backup from before the sign-in brings its own "Persönlich" and takes
    /// the account's off the device. The two become one again, as at the first
    /// sync: the account's area is fetched into the imported one.
    private func adoptAccountPersonalAfterImport(remote: [UUID], state: inout SyncState) async throws {
        let removed = remote.filter { state.households[SyncFormat.key($0)]?.removedHere == true }
        // Only for an area the account has never seen.
        let unknown = BudgetGroup.personalAreas(in: try mapping.groups())
            .filter { !$0.isArchived && state.households[SyncFormat.key($0.id)] == nil }
        guard !removed.isEmpty, unknown.count == 1 else { return }
        let rows = try Self.rowKeys(in: context)[SyncFormat.key(unknown[0].id)] ?? []
        try await adoptAccountPersonal(remote: remote, among: removed) { target in
            let key = SyncFormat.key(target)
            let importedAt = state.households[key]?.importedAt
            state.households[key] = nil
            if let importedAt {
                // Still "removed here": if the run ends before the ID changes,
                // the next one tries again.
                var imported = SyncState.Household()
                imported.removedHere = true
                imported.imported = rows
                imported.importedAt = importedAt
                imported.awaitsImportDownload = true
                state.households[key] = imported
            }
            // What was noted about the area is not about the imported one.
            state.areaPrefs?[key] = nil
            state.areaCurrencies?[key] = nil
            // Stored before the ID changes: should the run end here, the old
            // memory would read the account's rows as deleted on this device.
            try saveState(state)
        }
    }

    /// The status of the area if this error comes from its pause. Only the
    /// server can tell: a refusal while the account may sync is a real error.
    private func pause(behind error: Error, in household: UUID) async -> SharingStatus? {
        guard case SyncError.accessRefused = error,
              let status = try? await backend.sharingStatus(of: household),
              !status.canSync else { return nil }
        return status
    }

    /// `localChanges` false: nothing was saved here since the last run, so
    /// areas already known only look for news on the server. Skips hashing the
    /// whole store (dating, upload check, foreign IDs) for the idle interval.
    func sync(localChanges: Bool = true) async throws -> SyncReport {
        var report = SyncReport()
        var state = loadState()
        // Before any network call, so a change made offline is dated.
        if localChanges { try? noteLocalChanges(state: &state) }

        let remote = try await backend.householdIDs()
        if state.households.isEmpty {
            try await adoptAccountPersonal(remote: remote)
        } else {
            try await adoptAccountPersonalAfterImport(remote: remote, state: &state)
        }
        let local = try mapping.groups().map(\.id)
        let others = otherStates()
        // A household that is only local is new; one only remote is for a new
        // device. One that vanished locally is deliberately left alone: whole
        // areas are never deleted by the sync.
        for id in Set(local).union(remote) {
            let key = SyncFormat.key(id)
            let isLocal = local.contains(id)
            var parked: SyncState.Household?
            if state.households[key]?.detached == true {
                guard remote.contains(id) else { continue }
                parked = state.households[key]
                // Back in the account: start over, taking its rows first.
                state.households[key] = nil
            }
            if state.households[key]?.removedHere == true {
                if isLocal {
                    state.households[key]?.removedHere = nil
                } else if remote.contains(id) {
                    state.households[key] = nil
                }
            }
            // Changes made since a switch back are told apart from the copy's.
            var restarting: SyncState.Household?
            if isLocal, let switched = parked?.switched {
                var known = SyncState.Household()
                known.fingerprints = switched
                known.receipts = parked?.switchedReceipts
                known.versions = parked?.versions
                known.unsendable = parked?.unsendable
                restarting = known
            }
            if !isLocal && state.households[key] != nil { continue }
            // An area fetched anew arrives with default order and currency. What
            // was noted before would make those look like changes made here and
            // send them to everyone.
            if !isLocal && remote.contains(id) && state.households[key] == nil {
                state.areaPrefs?[key] = nil
                state.areaCurrencies?[key] = nil
            }
            if state.households[key] != nil && !remote.contains(id) {
                let name = try mapping.groups().first { $0.id == id }?.name ?? String(localized: "Unbekannt")
                report.lostAreas.append(SyncLostArea(id: id, name: name))
                continue
            }
            // Only an area synced before and untouched here can skip the upload.
            let listensOnly = !localChanges && isLocal && parked == nil && state.households[key] != nil
                && state.households[key]?.imported == nil
            do {
                // First contact: take the server's rows first, so a stale
                // local copy cannot overwrite them.
                if remote.contains(id),
                   state.households[key] == nil || state.households[key]?.awaitsImportDownload == true {
                    if state.households[key] == nil { state.households[key] = restarting }
                    try await pull(id, state: &state, report: &report, afterSwitch: restarting != nil)
                }
                if remote.contains(id), !listensOnly {
                    try await renewForeignIDs(in: id, remote: remote, others: others, state: &state)
                }
                if !listensOnly {
                    let revived = remote.contains(id) ? try await reviveImported(in: id, state: &state) : []
                    try await push(id, existsRemotely: remote.contains(id), revived: revived, state: &state, report: &report)
                    // Sent; a deletion from now on counts again.
                    if state.households[key]?.imported != nil {
                        state.households[key]?.imported = nil
                        state.households[key]?.importedAt = nil
                        try saveState(state)
                    }
                }
                try await pull(id, state: &state, report: &report)
            } catch let error as CancellationError {
                throw error
            } catch SyncError.tooManyDeletions(let name, let count) {
                report.failedAreas.insert(id)
                report.heldDeletions.append(SyncHeldDeletions(id: id, name: name, count: count))
                report.problems.append(SyncError.tooManyDeletions(household: name, count: count).errorDescription ?? "")
            } catch {
                if let status = await pause(behind: error, in: id) {
                    report.pausedAreas[id] = status
                } else {
                    // One failing area must not keep the others from syncing.
                    report.failedAreas.insert(id)
                    let name = (try? mapping.groups().first { $0.id == id }?.name) ?? String(localized: "Unbekannt")
                    report.problems.append(String(localized: "„\(name)“: \(ServerMessage.german(error))"))
                }
            }
            // Nothing arrived: the memory still has to know the area, also
            // when something later saves it. A download that went through has
            // moved the cursor, or there was nothing to take.
            if let parked, state.households[key] == nil || state.households[key] == restarting {
                state.households[key] = parked
            }
        }
        do {
            try await syncAreaPrefs(remote: remote, state: &state)
        } catch let error as CancellationError {
            throw error
        } catch {
            report.problems.append(String(localized: "Reihenfolge der Bereiche: \(ServerMessage.german(error))"))
        }
        do {
            try await syncAreaCurrencies(remote: remote, state: &state)
        } catch let error as CancellationError {
            throw error
        } catch {
            report.problems.append(String(localized: "Währung der Bereiche: \(ServerMessage.german(error))"))
        }
        do {
            try await syncLimitHistories(paused: Set(report.pausedAreas.keys), state: &state)
        } catch let error as CancellationError {
            throw error
        } catch {
            report.problems.append(String(localized: "Limits früherer Monate: \(ServerMessage.german(error))"))
        }
        do {
            try await syncSettings(state: &state)
        } catch let error as CancellationError {
            throw error
        } catch {
            report.problems.append(String(localized: "Einstellungen: \(ServerMessage.german(error))"))
        }
        return report
    }

    /// Dates the local changes without asking the server, for example right
    /// after a save while the automatic sync is off. Without this a change
    /// would only be dated when the person syncs by hand, and an older change
    /// would then win over a newer one from another device.
    func noteChanges() throws {
        var state = loadState()
        try noteLocalChanges(state: &state)
    }

    /// The deletions held back in this area were not wanted: what is missing
    /// here comes back from the account with the next sync. Changes made here
    /// to the other entries stay and are uploaded as usual.
    func restoreMissing(in household: UUID) throws {
        var state = loadState()
        let key = SyncFormat.key(household)
        guard var known = state.households[key],
              let group = try mapping.groups().first(where: { $0.id == household }) else { return }
        let current = mapping.rows(for: group)
        for fingerprintKey in known.fingerprints.keys {
            let parts = fingerprintKey.split(separator: "/").map(String.init)
            guard parts.count == 2, let table = SyncTable(rawValue: parts[0]),
                  current[table]?[parts[1]] == nil else { continue }
            // Without a fingerprint the row is new to this device again.
            known.fingerprints[fingerprintKey] = nil
            known.changedAt?[fingerprintKey] = nil
        }
        // From the start, so the rows synced long ago are downloaded too.
        known.cursor = 0
        known.allowedDeletions = nil
        // The account's state is wanted: an import noted before no longer
        // brings anything back, or a deleted entry could return next to the
        // one that replaced it.
        known.imported = nil
        known.importedAt = nil
        state.households[key] = known
        try saveState(state)
    }

    /// Remembers when changes were first seen that the server does not have.
    /// A sync that fails for lack of a connection still dates them.
    private func noteLocalChanges(state: inout SyncState) throws {
        var touched = false
        for group in try mapping.groups() {
            let key = SyncFormat.key(group.id)
            guard var known = state.households[key], known.detached != true else { continue }
            let current = mapping.rows(for: group)
            var dates = known.changedAt ?? [:]
            for (fingerprintKey, synced) in known.fingerprints {
                let parts = fingerprintKey.split(separator: "/").map(String.init)
                guard parts.count == 2, let table = SyncTable(rawValue: parts[0]),
                      let row = current[table]?[parts[1]] else { continue }
                if Self.fingerprint(row) != synced {
                    if dates[fingerprintKey] == nil { dates[fingerprintKey] = now() }
                } else {
                    // Back to what the server has.
                    dates[fingerprintKey] = nil
                }
            }
            let new = dates.isEmpty ? nil : dates
            if new != known.changedAt {
                known.changedAt = new
                state.households[key] = known
                touched = true
            }
        }
        if touched { try saveState(state) }
    }

    /// Row keys whose change here is older than the server's version.
    private func supersededByServer(
        _ table: SyncTable,
        changed: [String: SyncRow],
        known: SyncState.Household
    ) async throws -> [String] {
        // New rows have nothing on the server to lose against.
        let candidates = changed.keys.filter { known.fingerprints["\(table.rawValue)/\($0)"] != nil }.sorted()
        guard !candidates.isEmpty else { return [] }
        let server = try await backend.versions(of: candidates, in: table)
        return candidates.filter { rowKey in
            let key = "\(table.rawValue)/\(rowKey)"
            return SyncConflict.serverWins(
                base: known.versions?[key],
                server: server[rowKey],
                changedAt: known.changedAt?[key]
            )
        }
    }

    // MARK: - Upload

    private func push(
        _ household: UUID,
        existsRemotely: Bool,
        revived: Set<String>,
        state: inout SyncState,
        report: inout SyncReport
    ) async throws {
        guard let group = try mapping.groups().first(where: { $0.id == household }) else { return }
        let key = SyncFormat.key(household)
        var known = state.households[key] ?? SyncState.Household()
        let current = mapping.rows(for: group)

        // Deletions: rows this device has synced before and no longer has.
        var deletions: [SyncTable: [String]] = [:]
        for fingerprintKey in known.fingerprints.keys {
            let parts = fingerprintKey.split(separator: "/").map(String.init)
            guard parts.count == 2, let table = SyncTable(rawValue: parts[0]),
                  current[table]?[parts[1]] == nil else { continue }
            deletions[table, default: []].append(parts[1])
        }
        // Rows the server does not have like this.
        var pending: [SyncTable: [String: SyncRow]] = [:]
        for (table, rows) in current {
            let changed = rows.filter { rowKey, row in
                let key = "\(table.rawValue)/\(rowKey)"
                return state.held?.contains(key) != true && known.fingerprints[key] != Self.fingerprint(row)
            }
            if !changed.isEmpty { pending[table] = changed }
        }
        // `household_seq` refuses while the area is paused. Asked before
        // anything is sent or held back: a paused area stays as it is.
        if existsRemotely, !deletions.isEmpty || !pending.isEmpty {
            _ = try await backend.sequence(of: household)
        }
        let deletionCount = deletions.values.reduce(0) { $0 + $1.count }
        // A wiped or half-loaded store must not empty the server, unless the
        // person confirmed these deletions (see `allowDeletions`).
        if Self.holdsDeletions(deletionCount, synced: known.fingerprints.count, allowed: known.allowedDeletions) {
            throw SyncError.tooManyDeletions(household: group.name, count: deletionCount)
        }

        var exists = existsRemotely
        for table in SyncTable.allCases {
            var changed = pending[table] ?? [:]
            // A newer version on the server is not replaced by an older change.
            // The row counts as synced, so the download takes the server's.
            let superseded = changed.isEmpty
                ? []
                : try await supersededByServer(table, changed: changed, known: known)
            for rowKey in superseded {
                let key = "\(table.rawValue)/\(rowKey)"
                known.fingerprints[key] = changed[rowKey].map(Self.fingerprint)
                known.changedAt?[key] = nil
                changed[rowKey] = nil
                report.supersededLocally += 1
            }
            if !superseded.isEmpty {
                state.households[key] = known
                try saveState(state)
            }
            guard !changed.isEmpty else { continue }
            var outgoing = changed
            var obsoleteFiles: [String] = []
            var receipts = known.receipts ?? [:]
            if table == .transactions {
                try await uploadReceipts(&outgoing, in: household, known: &known, report: &report)
                for (rowKey, row) in outgoing where row[SyncReceipt.column] != nil {
                    let path = row.string(SyncReceipt.column)
                    if let old = receipts[rowKey], old != path { obsoleteFiles.append(old) }
                    receipts[rowKey] = path
                }
            }
            // A budget archived before the date was recorded: for a new row the
            // server would take today. The last change stands in, as it does
            // here (`Budget.countsTowardsLimit`). An existing row keeps the
            // account's date.
            if table == .budgets {
                for (rowKey, row) in outgoing where known.fingerprints["\(table.rawValue)/\(rowKey)"] == nil
                    && row.bool("is_archived") == true && row[SyncMapping.archiveDateColumn] == nil {
                    if let date = try mapping.lastChange(ofBudget: rowKey) {
                        outgoing[rowKey]?[SyncMapping.archiveDateColumn] = SyncFormat.timestamp(date)
                    }
                }
            }
            // The same ID may have been deleted before. What the person makes
            // again has to say so, or the server keeps it deleted.
            for rowKey in outgoing.keys where known.fingerprints["\(table.rawValue)/\(rowKey)"] == nil {
                guard revived.contains("\(table.rawValue)/\(rowKey)")
                    || Self.isMadeByHand(rowKey, table: table, in: current) else { continue }
                outgoing[rowKey]?["deleted_at"] = .null
                // The old file went with the deletion.
                if table == .transactions, outgoing[rowKey]?[SyncReceipt.column] == nil {
                    outgoing[rowKey]?[SyncReceipt.column] = .null
                }
            }
            // Only budgets the server already has: a new one has no trigger to
            // get ahead of.
            if table == .budgets {
                let changed = (group.budgets ?? []).filter {
                    let key = SyncFormat.key($0.id)
                    return outgoing[key] != nil && known.fingerprints["\(table.rawValue)/\(key)"] != nil
                }
                try await sendHistories(ofNewLimits: changed, state: state)
            }
            let rows = outgoing.sorted { $0.key < $1.key }.map(\.value)
            if table == .households && !exists {
                // The currency is chosen when the area is made; later changes
                // go through `syncAreaCurrencies`.
                var first = rows[0]
                first[SyncMapping.currencyColumn] = .string(group.currencyRawValue)
                try await backend.createHousehold(first)
                exists = true
            } else {
                // One request must not mix rows with different columns, or the
                // missing ones would be written as empty.
                // Large areas go in portions, so no single request grows too big.
                do {
                    for batch in Dictionary(grouping: rows, by: { Set($0.keys) }).values {
                        for portion in Self.portions(batch, of: Self.uploadPortion) {
                            try await backend.upsert(portion, into: table)
                        }
                    }
                } catch SyncError.tableMissing where table == .installmentPlans {
                    // The plans wait here; the rest of the area still goes.
                    continue
                }
            }
            if table == .transactions {
                known.receipts = receipts
                // A file left behind is harmless, so failing here is fine.
                if !obsoleteFiles.isEmpty { try? await backend.deleteReceipts(obsoleteFiles) }
            }
            for (rowKey, row) in changed {
                known.fingerprints["\(table.rawValue)/\(rowKey)"] = Self.fingerprint(row)
                known.changedAt?["\(table.rawValue)/\(rowKey)"] = nil
            }
            report.uploaded += rows.count
            // Remember each finished step, so an interrupted run resumes.
            state.households[key] = known
            try saveState(state)
        }

        for table in SyncTable.allCases.reversed() {
            guard let rowKeys = deletions[table], !rowKeys.isEmpty else { continue }
            // The IDs travel in the URL, so they go in portions; each finished
            // portion is remembered.
            for portion in Self.portions(rowKeys.sorted(), of: Self.deletionPortion) {
                try await backend.markDeleted(portion, in: table)
                // In a pause the server changes nothing and says nothing. Only
                // an area that is still open counts the deletion as sent.
                _ = try await backend.sequence(of: household)
                for rowKey in portion {
                    known.fingerprints["\(table.rawValue)/\(rowKey)"] = nil
                }
                report.deletedRemotely += portion.count
                if table == .transactions {
                    let files = portion.compactMap { known.receipts?.removeValue(forKey: $0) }
                    if !files.isEmpty { try? await backend.deleteReceipts(files) }
                }
                state.households[key] = known
                try saveState(state)
            }
        }
        // A confirmation of many deletions is used up once they are through.
        known.allowedDeletions = nil
        state.households[key] = known
        try saveState(state)
    }

    /// Rows per request when deleting (IDs in the URL) and uploading.
    static let deletionPortion = 100
    static let uploadPortion = 500

    static func portions<T>(_ items: [T], of size: Int) -> [[T]] {
        stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }

    static func holdsDeletions(_ count: Int, synced: Int, allowed: Int?) -> Bool {
        guard count > 20 && count * 2 > synced else { return false }
        guard let allowed else { return true }
        return count > allowed
    }

    /// Entries whose ID does not depend on when they were made, and which only
    /// a person makes anew: a month's budget, and a fixed cost booked by hand
    /// with what it takes from a savings goal. Automatic bookings must stay
    /// deleted, also on a device that has not heard of the deletion yet.
    private static func isMadeByHand(
        _ rowKey: String,
        table: SyncTable,
        in rows: [SyncTable: [String: SyncRow]]
    ) -> Bool {
        func bookedByHand(_ row: SyncRow?) -> Bool {
            row?["fixed_cost_booking_automatic"] == .bool(false)
        }
        switch table {
        case .allocations:
            return true
        case .transactions:
            return bookedByHand(rows[table]?[rowKey])
        case .contributions:
            guard let transaction = rows[table]?[rowKey]?.string("transaction_id") else { return false }
            return bookedByHand(rows[.transactions]?[transaction])
        default:
            return false
        }
    }

    /// Puts the files on the server before the rows point to them. A row only
    /// carries the receipt column if there is something to say about it, so a
    /// device without the receipt does not remove it elsewhere.
    private func uploadReceipts(
        _ rows: inout [String: SyncRow],
        in household: UUID,
        known: inout SyncState.Household,
        report: inout SyncReport
    ) async throws {
        let synced = known.receipts ?? [:]
        var unsendable = known.unsendable ?? []
        for (rowKey, row) in rows {
            guard let path = row.string(SyncReceipt.column) else {
                // It had one on the server and lost it here.
                if synced[rowKey] != nil { rows[rowKey]?[SyncReceipt.column] = .null }
                continue
            }
            guard synced[rowKey] != path else { continue }
            let data = unsendable.contains(path)
                ? nil
                : try mapping.receiptData(rowKey: rowKey).map(SyncReceipt.prepared)
            if let data, data.count <= SyncReceipt.sizeLimit {
                do {
                    try await backend.uploadReceipt(data, path: path)
                    continue
                } catch SyncError.receiptRefused {
                    // A pause refuses every file; this one is not to be given
                    // up for it.
                    _ = try await backend.sequence(of: household)
                    // The booking still has to arrive.
                }
            }
            // Too large, refused or gone: the row goes without it.
            rows[rowKey]?[SyncReceipt.column] = nil
            if !unsendable.contains(path) {
                unsendable.insert(path)
                if data != nil { report.skippedReceipts += 1 }
            }
        }
        known.unsendable = unsendable
    }

    // MARK: - Download

    private func pull(
        _ household: UUID,
        state: inout SyncState,
        report: inout SyncReport,
        afterSwitch: Bool = false
    ) async throws {
        let key = SyncFormat.key(household)
        var known = state.households[key] ?? SyncState.Household()
        let upTo = try await backend.sequence(of: household)
        let lacksPlans = known.hasPlans != true
        let lacksArchiveDates = known.hasArchiveDates != true
        guard upTo > known.cursor || lacksPlans || lacksArchiveDates else { return }

        var incoming: [SyncTable: [SyncRow]] = [:]
        var hasPlans = true
        for table in SyncTable.allCases {
            let fromStart = (table == .installmentPlans && lacksPlans)
                || (table == .budgets && lacksArchiveDates)
            let after = fromStart ? 0 : known.cursor
            do {
                incoming[table] = try await backend.rows(table, household: household, after: after, upTo: upTo)
            } catch SyncError.tableMissing where table == .installmentPlans {
                hasPlans = false
            }
        }

        // Fetch missing receipts first: writing below must not be interrupted.
        // They wait on disk, not in memory, so a restore with many receipts
        // does not hold all of them at once.
        var files: [String: URL] = [:]
        let staging = URL.temporaryDirectory.appending(path: "sync-receipts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        let present = try mapping.groups().first { $0.id == household }
            .map { mapping.rows(for: $0)[.transactions] ?? [:] } ?? [:]
        for row in incoming[.transactions] ?? [] where !row.isDeleted {
            guard let rowKey = row.string("id"), let path = row.string(SyncReceipt.column),
                  // Only a file in this booking's own folder is taken.
                  SyncReceipt.belongs(path, household: household, transaction: rowKey),
                  present[rowKey]?.string(SyncReceipt.column) != path else { continue }
            guard let data = try await backend.downloadReceipt(path: path) else { continue }
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let url = staging.appending(path: rowKey)
            try data.write(to: url)
            files[rowKey] = url
        }

        // A pause that began meanwhile answers with no rows instead of an
        // error. The counter must not move past changes that did not arrive.
        _ = try await backend.sequence(of: household)

        // Rows changed or deleted here since the last sync, for example while
        // this download was running, are not overwritten. The next upload
        // sends them. A deletion from the server still wins.
        try context.save()
        let before = try mapping.groups().first { $0.id == household }.map { mapping.rows(for: $0) } ?? [:]
        func hasLocalChange(_ table: SyncTable, _ row: SyncRow) -> Bool {
            guard let rowKey = row.string("id"),
                  let synced = known.fingerprints["\(table.rawValue)/\(rowKey)"] else { return false }
            guard let local = before[table]?[rowKey] else { return true }
            guard Self.fingerprint(local) != synced else { return false }
            // Right after a switch back the upload has not asked yet whether
            // someone else changed the row since; if so, theirs counts.
            if afterSwitch {
                let key = "\(table.rawValue)/\(rowKey)"
                guard Self.isUnchanged(row, since: known.versions?[key]) else {
                    report.supersededLocally += 1
                    return false
                }
                // Dated now: if the upload fails, a later change by someone
                // else still wins over this one.
                known.changedAt = (known.changedAt ?? [:]).merging([key: now()]) { old, _ in old }
            }
            return true
        }

        var applied: [(SyncTable, String)] = []
        var serverReceipts: [String: String] = [:]
        var deletedRates: [(plan: UUID, date: Date)] = []
        do {
            for table in SyncTable.allCases {
                for row in incoming[table] ?? [] where !row.isDeleted && !hasLocalChange(table, row) {
                    let rowKey = row.string("id") ?? ""
                    try mapping.apply(
                        row,
                        table: table,
                        receipt: table == .transactions
                            ? try files[rowKey].map { try Data(contentsOf: $0, options: .mappedIfSafe) }
                            : nil,
                        receiptWasSynced: known.receipts?[rowKey] != nil
                    )
                    applied.append((table, rowKey))
                    if let version = row.string("updated_at") {
                        known.versions = (known.versions ?? [:]).merging(["\(table.rawValue)/\(rowKey)": version]) { _, new in new }
                    }
                    if table == .transactions {
                        // Only a file in this booking's own folder is noted; a
                        // path to another booking's file must never be deleted
                        // or replaced from here.
                        serverReceipts[rowKey] = row.string(SyncReceipt.column).flatMap {
                            SyncReceipt.belongs($0, household: household, transaction: rowKey) ? $0 : nil
                        }
                    }
                }
            }
            for table in SyncTable.allCases.reversed() {
                for row in incoming[table] ?? [] where row.isDeleted {
                    guard let rowKey = row.string("id") else { continue }
                    // Brought back by a backup: stays, the next upload says so.
                    if known.awaitsImportDownload == true,
                       Self.isImportedDeletion(row, table: table, known: known) { continue }
                    if table == .transactions, let rate = try mapping.automaticRate(rowKey: rowKey) {
                        deletedRates.append(rate)
                    }
                    try mapping.delete(rowKey: rowKey, table: table, household: household)
                    known.fingerprints["\(table.rawValue)/\(rowKey)"] = nil
                    known.versions?["\(table.rawValue)/\(rowKey)"] = nil
                    known.changedAt?["\(table.rawValue)/\(rowKey)"] = nil
                    if table == .transactions { known.receipts?[rowKey] = nil }
                }
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }

        // Fingerprint what is stored now, so applied rows are not sent back.
        if let group = try mapping.groups().first(where: { $0.id == household }) {
            let current = mapping.rows(for: group)
            for (table, rowKey) in applied {
                if var row = current[table]?[rowKey] {
                    if table == .transactions {
                        var receipts = known.receipts ?? [:]
                        receipts[rowKey] = serverReceipts[rowKey]
                        known.receipts = receipts
                        // A receipt the server lacks still has to be uploaded.
                        if serverReceipts[rowKey] == nil,
                           let path = row.string(SyncReceipt.column),
                           known.unsendable?.contains(path) != true {
                            row[SyncReceipt.column] = nil
                        }
                    }
                    known.fingerprints["\(table.rawValue)/\(rowKey)"] = Self.fingerprint(row)
                }
            }
        }
        // After the fingerprints, so the next upload sends the changed plan.
        if !deletedRates.isEmpty {
            for rate in deletedRates { try mapping.skip(rate.date, inPlan: rate.plan) }
            try context.save()
        }
        report.received += incoming.values.reduce(0) { $0 + $1.count }
        known.hasPlans = hasPlans
        // Without the column on the server, ask again next time.
        known.hasArchiveDates = (incoming[.budgets] ?? []).allSatisfy { $0[SyncMapping.archiveDateColumn] != nil }
        known.cursor = upTo
        known.awaitsImportDownload = nil
        state.households[key] = known
        try saveState(state)
    }

    /// Whether a row on the server is still the version this device last saw.
    private static func isUnchanged(_ row: SyncRow, since version: String?) -> Bool {
        guard let version, let current = row.string("updated_at") else { return false }
        if version == current { return true }
        guard let old = SyncFormat.date(fromTimestamp: version),
              let new = SyncFormat.date(fromTimestamp: current) else { return false }
        return old == new
    }

    static func fingerprint(_ row: SyncRow) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(row)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
