import Foundation
import SwiftData

/// A backup import brings back entries deleted since it was made. The server
/// keeps a deleted row deleted unless an upload says otherwise, so the sync
/// memory notes what the backup held, and the next upload says so for exactly
/// the rows the account holds as deleted.
extension SyncState {
    /// `areas` are the household keys that were on this device before. One the
    /// backup does not have was taken off by the import, not by the person,
    /// so it is fetched again.
    mutating func noteImport(_ rows: [String: Set<String>], replacing areas: Set<String>, at date: Date) {
        for key in areas where rows[key] == nil && households[key]?.detached != true {
            households[key]?.removedHere = true
            // Should it turn out to be the account's "Persönlich", the backup
            // brought another one: its rows are noted when the two become one.
            households[key]?.importedAt = date
        }
        for (key, imported) in rows where households[key] != nil && households[key]?.detached != true {
            households[key]?.imported = imported
            households[key]?.importedAt = date
        }
    }
}

extension SyncEngine {
    /// "table/rowKey" of everything on this device, by household key. Areas
    /// themselves are left out: the sync never deletes them.
    static func rowKeys(in context: ModelContext) throws -> [String: Set<String>] {
        let mapping = SyncMapping(context: context)
        var result: [String: Set<String>] = [:]
        for group in try mapping.groups() {
            var keys = Set<String>()
            for (table, rows) in mapping.rows(for: group) where table != .households {
                keys.formUnion(rows.keys.map { "\(table.rawValue)/\($0)" })
            }
            result[SyncFormat.key(group.id)] = keys
        }
        return result
    }

    /// The household keys of the areas on this device.
    static func areaKeys(in context: ModelContext) throws -> Set<String> {
        Set(try SyncMapping(context: context).groups().map { SyncFormat.key($0.id) })
    }

    /// Notes a just imported backup for every account this device has synced
    /// with: deletions are an account's own, so this only ever matters there.
    static func noteImport(in context: ModelContext, replacing areas: Set<String>, at date: Date = .now) throws {
        let rows = try rowKeys(in: context)
        for store in SyncStateStore.all() {
            var state = store.load()
            state.noteImport(rows, replacing: areas, at: date)
            try store.save(state)
        }
    }

    /// A row the backup held and the account deleted before the import.
    static func isImportedDeletion(_ row: SyncRow, table: SyncTable, known: SyncState.Household) -> Bool {
        guard let rowKey = row.string("id"), known.imported?.contains("\(table.rawValue)/\(rowKey)") == true,
              let importedAt = known.importedAt,
              let deleted = row.string("deleted_at"),
              let date = SyncFormat.date(fromTimestamp: deleted) else { return false }
        // The device clock and the server's may differ a little.
        return date <= importedAt.addingTimeInterval(300)
    }

    /// The imported rows of this area that the account deleted before the
    /// import. They count as new to the server again. Also in a shared area,
    /// whoever deleted them: a backup is a backup.
    func reviveImported(in household: UUID, state: inout SyncState) async throws -> Set<String> {
        let key = SyncFormat.key(household)
        guard var known = state.households[key], known.imported != nil,
              known.importedAt != nil else { return [] }
        guard let group = try SyncMapping(context: context).groups().first(where: { $0.id == household }) else { return [] }
        let current = SyncMapping(context: context).rows(for: group)
        let upTo = try await backend.sequence(of: household)
        var revived = Set<String>()
        for table in SyncTable.allCases where table != .households {
            let rows: [SyncRow]
            do {
                rows = try await backend.rows(table, household: household, after: 0, upTo: upTo)
            } catch SyncError.tableMissing where table == .installmentPlans {
                continue
            }
            for row in rows {
                guard let rowKey = row.string("id"), current[table]?[rowKey] != nil,
                      Self.isImportedDeletion(row, table: table, known: known) else { continue }
                let fingerprintKey = "\(table.rawValue)/\(rowKey)"
                known.fingerprints[fingerprintKey] = nil
                known.versions?[fingerprintKey] = nil
                known.changedAt?[fingerprintKey] = nil
                // The file went with the deletion and is sent again.
                if table == .transactions { known.receipts?[rowKey] = nil }
                revived.insert(fingerprintKey)
            }
        }
        state.households[key] = known
        return revived
    }
}
