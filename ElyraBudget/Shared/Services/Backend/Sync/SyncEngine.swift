#if DEBUG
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
}

/// What this device knows the server has.
struct SyncState: Codable, Equatable {
    struct Household: Codable, Equatable {
        var cursor = 0
        /// "table/rowKey" to a fingerprint of the row as last synced.
        var fingerprints: [String: String] = [:]
    }

    var households: [String: Household] = [:]
    /// "table/rowKey" of entries the user chose to keep on this device only.
    var held: Set<String>?
    /// Held entries to take off this device once the transfer is verified.
    var obsolete: Set<String>?
}

struct SyncReport: Equatable {
    var uploaded = 0
    var deletedRemotely = 0
    var received = 0
    var problems: [String] = []
}

enum SyncError: Error, LocalizedError, Equatable {
    case tooManyDeletions(household: String, count: Int)
    case householdBelongsToSomeoneElse

    var errorDescription: String? {
        switch self {
        case .tooManyDeletions(let household, let count):
            return "Abgleich von „\(household)“ angehalten: \(count) Einträge würden auf einmal gelöscht."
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

    private var mapping: SyncMapping { SyncMapping(context: context) }

    func sync() async throws -> SyncReport {
        var report = SyncReport()
        var state = loadState()

        let remote = try await backend.householdIDs()
        let local = try mapping.groups().map(\.id)
        // A household that is only local is new; one only remote is for a new
        // device. One that vanished locally is deliberately left alone: whole
        // areas are never deleted by the sync.
        for id in Set(local).union(remote) {
            let key = SyncFormat.key(id)
            let isLocal = local.contains(id)
            if !isLocal && state.households[key] != nil { continue }
            if state.households[key] != nil && !remote.contains(id) {
                report.problems.append("Ein Bereich ist nicht mehr mit dir geteilt.")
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
                report.problems.append("„\(name)“: \(error.localizedDescription)")
            }
        }
        return report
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
            let changed = (current[table] ?? [:]).filter { rowKey, row in
                let key = "\(table.rawValue)/\(rowKey)"
                return state.held?.contains(key) != true
                    && known.fingerprints[key] != Self.fingerprint(row)
            }
            guard !changed.isEmpty else { continue }
            let rows = changed.sorted { $0.key < $1.key }.map(\.value)
            if table == .households && !exists {
                try await backend.createHousehold(rows[0])
                exists = true
            } else {
                try await backend.upsert(rows, into: table)
            }
            for (rowKey, row) in changed {
                known.fingerprints["\(table.rawValue)/\(rowKey)"] = Self.fingerprint(row)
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
            state.households[key] = known
            try saveState(state)
        }
        state.households[key] = known
        try saveState(state)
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
        do {
            for table in SyncTable.allCases {
                for row in incoming[table] ?? [] where !row.isDeleted && !hasLocalChange(table, row) {
                    try mapping.apply(row, table: table)
                    if let rowKey = row.string("id") { applied.append((table, rowKey)) }
                }
            }
            for table in SyncTable.allCases.reversed() {
                for row in incoming[table] ?? [] where row.isDeleted {
                    guard let rowKey = row.string("id") else { continue }
                    try mapping.delete(rowKey: rowKey, table: table, household: household)
                    known.fingerprints["\(table.rawValue)/\(rowKey)"] = nil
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
                if let row = current[table]?[rowKey] {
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
