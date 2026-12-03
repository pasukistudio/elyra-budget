#if ACCOUNT
import CryptoKit
import Foundation
import SwiftData

/// What the engine needs from a server.
@MainActor
protocol SyncBackend {
    /// Households the signed-in account is a member of.
    func householdIDs() async throws -> [UUID]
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
        var detached: Bool?
        /// "table/rowKey" to the server's `updated_at` of the row as last seen.
        var versions: [String: String]?
        /// "table/rowKey" to when this device first noticed a local change that
        /// is not uploaded yet, for example one made offline.
        var changedAt: [String: Date]?
    }

    var households: [String: Household] = [:]
    /// Settings of the account as last synced, by table and column.
    var account: [String: [String: String]]?
    /// Sorting and archiving of each area as last synced, by household key.
    var areaPrefs: [String: AreaPref]?
    /// The server had no place for `areaPrefs`; not asked again before this time.
    var areaPrefsRetry: Date?
    /// "table/rowKey" of entries the user chose to keep on this device only.
    var held: Set<String>?
    /// Held entries to take off this device once the transfer is verified.
    var obsolete: Set<String>?
}

/// An area this device once synced that the account no longer gives it, for
/// example after being removed from it.
struct SyncLostArea: Identifiable, Equatable {
    let id: UUID
    var name: String
}

struct SyncReport: Equatable {
    var uploaded = 0
    var deletedRemotely = 0
    var received = 0
    /// Receipts the server does not take; they stay on this device.
    var skippedReceipts = 0
    var problems: [String] = []
    var lostAreas: [SyncLostArea] = []
    /// Local changes not uploaded because the server has a newer version.
    var supersededLocally = 0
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

    var errorDescription: String? {
        switch self {
        case .tooManyDeletions(let household, let count):
            return "Abgleich von „\(household)“ angehalten: \(count) Einträge würden auf einmal gelöscht."
        case .receiptRefused:
            return "Der Beleg wurde nicht angenommen."
        case .receiptsNotRemoved:
            return "Die Belege konnten nicht entfernt werden."
        case .householdBelongsToSomeoneElse:
            return "Dieser Bereich wurde schon von jemand anderem angelegt. Lass dir einen Einladungscode geben und tritt bei."
        }
    }
}

/// Compares the local data with what was last synced. This catches every
/// write, including cascades and iCloud imports, without hooks in the app.
@MainActor
struct SyncEngine {
    let context: ModelContext
    let backend: any SyncBackend
    var loadState: () -> SyncState
    var saveState: (SyncState) throws -> Void
    /// The device clock; only used to tell when a local change was made.
    var now: () -> Date = { .now }

    private var mapping: SyncMapping { SyncMapping(context: context) }

    /// First contact with an account: if the account already has a "Persönlich"
    /// and this device has its own, the two would live side by side. The local
    /// one takes the account's id instead, so its content joins the account's
    /// area and nothing is lost. If it is not clear (several of that name on
    /// either side), both stay as they are.
    private func adoptAccountPersonal(remote: [UUID]) async throws {
        let mine = try mapping.groups().filter { $0.isPersonal && !$0.isArchived }
        guard mine.count == 1, let group = mine.first, !remote.contains(group.id) else { return }
        var candidates: [UUID] = []
        for id in remote {
            let rows = try await backend.rows(.households, household: id, after: 0, upTo: try await backend.sequence(of: id))
            guard let row = rows.last(where: { $0.string("id") == SyncFormat.key(id) }),
                  row.string("deleted_at") == nil,
                  row.bool("is_archived") != true,
                  row.string("name")?.caseInsensitiveCompare("Persönlich") == .orderedSame else { continue }
            candidates.append(id)
        }
        guard candidates.count == 1, let target = candidates.first else { return }
        group.id = target
        try context.save()
    }

    func sync() async throws -> SyncReport {
        var report = SyncReport()
        var state = loadState()
        // Before any network call, so a change made offline is dated.
        try? noteLocalChanges(state: &state)

        let remote = try await backend.householdIDs()
        if state.households.isEmpty {
            try await adoptAccountPersonal(remote: remote)
        }
        let local = try mapping.groups().map(\.id)
        // A household that is only local is new; one only remote is for a new
        // device. One that vanished locally is deliberately left alone: whole
        // areas are never deleted by the sync.
        for id in Set(local).union(remote) {
            let key = SyncFormat.key(id)
            let isLocal = local.contains(id)
            if state.households[key]?.detached == true {
                guard remote.contains(id) else { continue }
                // Back in the account: start over, taking its rows first.
                state.households[key] = nil
            }
            if !isLocal && state.households[key] != nil { continue }
            if state.households[key] != nil && !remote.contains(id) {
                let name = try mapping.groups().first { $0.id == id }?.name ?? "Unbekannt"
                report.lostAreas.append(SyncLostArea(id: id, name: name))
                continue
            }
            do {
                if state.households[key] == nil {
                    // First contact: take the server's rows first, so a stale
                    // local copy cannot overwrite them.
                    if remote.contains(id) {
                        try await pull(id, state: &state, report: &report)
                    }
                    try await push(id, existsRemotely: remote.contains(id), state: &state, report: &report)
                } else {
                    try await push(id, existsRemotely: true, state: &state, report: &report)
                }
                try await pull(id, state: &state, report: &report)
            } catch let error as CancellationError {
                throw error
            } catch {
                // One failing area must not keep the others from syncing.
                let name = (try? mapping.groups().first { $0.id == id }?.name) ?? "Unbekannt"
                report.problems.append("„\(name)“: \(ServerMessage.german(error))")
            }
        }
        do {
            try await syncAreaPrefs(remote: remote, state: &state)
        } catch let error as CancellationError {
            throw error
        } catch {
            report.problems.append("Reihenfolge der Bereiche: \(ServerMessage.german(error))")
        }
        do {
            try await syncSettings(state: &state)
        } catch let error as CancellationError {
            throw error
        } catch {
            report.problems.append("Einstellungen: \(ServerMessage.german(error))")
        }
        return report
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
        let deletionCount = deletions.values.reduce(0) { $0 + $1.count }
        // A wiped or half-loaded store must not empty the server.
        if deletionCount > 20 && deletionCount * 2 > known.fingerprints.count {
            throw SyncError.tooManyDeletions(household: group.name, count: deletionCount)
        }

        var exists = existsRemotely
        for table in SyncTable.allCases {
            var changed = (current[table] ?? [:]).filter { rowKey, row in
                let key = "\(table.rawValue)/\(rowKey)"
                return state.held?.contains(key) != true
                    && known.fingerprints[key] != Self.fingerprint(row)
            }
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
                try await uploadReceipts(&outgoing, known: &known, report: &report)
                for (rowKey, row) in outgoing where row[SyncReceipt.column] != nil {
                    let path = row.string(SyncReceipt.column)
                    if let old = receipts[rowKey], old != path { obsoleteFiles.append(old) }
                    receipts[rowKey] = path
                }
            }
            // The same ID may have been deleted before. What the person makes
            // again has to say so, or the server keeps it deleted.
            for rowKey in outgoing.keys where known.fingerprints["\(table.rawValue)/\(rowKey)"] == nil {
                guard Self.isMadeByHand(rowKey, table: table, in: current) else { continue }
                outgoing[rowKey]?["deleted_at"] = .null
                // The old file went with the deletion.
                if table == .transactions, outgoing[rowKey]?[SyncReceipt.column] == nil {
                    outgoing[rowKey]?[SyncReceipt.column] = .null
                }
            }
            let rows = outgoing.sorted { $0.key < $1.key }.map(\.value)
            if table == .households && !exists {
                try await backend.createHousehold(rows[0])
                exists = true
            } else {
                // One request must not mix rows with different columns, or the
                // missing ones would be written as empty.
                for batch in Dictionary(grouping: rows, by: { Set($0.keys) }).values {
                    try await backend.upsert(batch, into: table)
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
            try await backend.markDeleted(rowKeys.sorted(), in: table)
            for rowKey in rowKeys {
                known.fingerprints["\(table.rawValue)/\(rowKey)"] = nil
            }
            report.deletedRemotely += rowKeys.count
            if table == .transactions {
                let files = rowKeys.compactMap { known.receipts?.removeValue(forKey: $0) }
                if !files.isEmpty { try? await backend.deleteReceipts(files) }
            }
            state.households[key] = known
            try saveState(state)
        }
        state.households[key] = known
        try saveState(state)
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
        report: inout SyncReport
    ) async throws {
        let key = SyncFormat.key(household)
        var known = state.households[key] ?? SyncState.Household()
        let upTo = try await backend.sequence(of: household)
        guard upTo > known.cursor else { return }

        var incoming: [SyncTable: [SyncRow]] = [:]
        for table in SyncTable.allCases {
            incoming[table] = try await backend.rows(table, household: household, after: known.cursor, upTo: upTo)
        }

        // Fetch missing receipts first: writing below must not be interrupted.
        var files: [String: Data] = [:]
        let present = try mapping.groups().first { $0.id == household }
            .map { mapping.rows(for: $0)[.transactions] ?? [:] } ?? [:]
        for row in incoming[.transactions] ?? [] where !row.isDeleted {
            guard let rowKey = row.string("id"), let path = row.string(SyncReceipt.column),
                  present[rowKey]?.string(SyncReceipt.column) != path else { continue }
            files[rowKey] = try await backend.downloadReceipt(path: path)
        }

        // Rows changed or deleted here since the last sync, for example while
        // this download was running, are not overwritten. The next upload
        // sends them. A deletion from the server still wins.
        try context.save()
        let before = try mapping.groups().first { $0.id == household }.map { mapping.rows(for: $0) } ?? [:]
        func hasLocalChange(_ table: SyncTable, _ row: SyncRow) -> Bool {
            guard let rowKey = row.string("id"),
                  let synced = known.fingerprints["\(table.rawValue)/\(rowKey)"] else { return false }
            guard let local = before[table]?[rowKey] else { return true }
            return Self.fingerprint(local) != synced
        }

        var applied: [(SyncTable, String)] = []
        var serverReceipts: [String: String] = [:]
        do {
            for table in SyncTable.allCases {
                for row in incoming[table] ?? [] where !row.isDeleted && !hasLocalChange(table, row) {
                    let rowKey = row.string("id") ?? ""
                    try mapping.apply(
                        row,
                        table: table,
                        receipt: table == .transactions ? files[rowKey] : nil,
                        receiptWasSynced: known.receipts?[rowKey] != nil
                    )
                    applied.append((table, rowKey))
                    if let version = row.string("updated_at") {
                        known.versions = (known.versions ?? [:]).merging(["\(table.rawValue)/\(rowKey)": version]) { _, new in new }
                    }
                    if table == .transactions { serverReceipts[rowKey] = row.string(SyncReceipt.column) }
                }
            }
            for table in SyncTable.allCases.reversed() {
                for row in incoming[table] ?? [] where row.isDeleted {
                    guard let rowKey = row.string("id") else { continue }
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
        report.received += incoming.values.reduce(0) { $0 + $1.count }
        known.cursor = upTo
        state.households[key] = known
        try saveState(state)
    }

    static func fingerprint(_ row: SyncRow) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(row)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
