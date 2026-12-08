import Foundation
import SwiftData

/// 1.6.2 and 1.6.3 left entries made in another account with their IDs when the
/// device came back (A → B → A). The server keeps those IDs for the other
/// account's area, so it refused the upload and the whole area stood still.
extension SyncEngine {
    /// Gives such entries of one of the account's areas new IDs before they are
    /// uploaded. Only on proof, never because the server refused something: the
    /// memory of another account lists the ID in an area this account is not a
    /// member of, this account has never synced it and cannot see it.
    ///
    /// In an area with further members nothing of theirs is replaced or
    /// deleted: what is missing here comes back, and a row someone else changed
    /// keeps their version.
    func renewForeignIDs(
        in household: UUID,
        remote: [UUID],
        others: [SyncState],
        state: inout SyncState
    ) async throws {
        let mapping = SyncMapping(context: context)
        guard let account, !others.isEmpty,
              let group = try mapping.groups().first(where: { $0.id == household }) else { return }
        let key = SyncFormat.key(household)
        var known = state.households[key] ?? SyncState.Household()

        let own = Set(remote.map(SyncFormat.key))
        var taken = Set<String>()
        for other in others {
            for (area, memory) in other.households where area != key && !own.contains(area) {
                taken.formUnion(memory.fingerprints.keys)
            }
        }
        var candidates: [SyncTable: [UUID]] = [:]
        let rows = mapping.rows(for: group)
        // The area itself is the account's, and a month's budget takes its ID
        // from the area.
        for table in SyncTable.allCases where table != .households && table != .allocations {
            let suspects = (rows[table] ?? [:]).keys.filter {
                let fingerprintKey = "\(table.rawValue)/\($0)"
                return taken.contains(fingerprintKey)
                    && known.fingerprints[fingerprintKey] == nil
                    && state.held?.contains(fingerprintKey) != true
            }.sorted()
            guard !suspects.isEmpty else { continue }
            let visible = try await backend.versions(of: suspects, in: table)
            let ids = suspects.filter { visible[$0] == nil }.compactMap(UUID.init(uuidString:))
            if !ids.isEmpty { candidates[table] = ids }
        }
        guard !candidates.isEmpty else { return }

        let accountKey = SyncFormat.key(account)
        func fresh(_ id: UUID) -> UUID { CopyOrigins.copyID(of: id, account: accountKey) }
        var map: [UUID: UUID] = [:]
        for table in [SyncTable.budgets, .fixedCosts, .installmentPlans, .savingsGoals] {
            for id in candidates[table] ?? [] { map[id] = fresh(id) }
        }

        // A booking made by a schedule takes its ID from the fixed cost or goal
        // and the day, as the schedulers of other devices do.
        let links = origins.links(origins.load())
        let transactions = group.transactions ?? []
        let contributions = (group.savingsGoals ?? []).flatMap { $0.contributions ?? [] }
        let derived = AccountCopy.derivedIDs(transactions) { id in
            let new = map[id] ?? id
            return (origins.family(of: id, in: links).subtracting([new]), new)
        }
        // Also those booked on this device from such a cost or goal after it
        // came back: they were never uploaded, and another device would book
        // the same day under the new ID.
        for (table, ids) in [(SyncTable.transactions, transactions.map(\.id)), (.contributions, contributions.map(\.id))] {
            let listed = Set(candidates[table] ?? [])
            let extra = ids.filter {
                derived[$0] != nil && !listed.contains($0)
                    && known.fingerprints["\(table.rawValue)/\(SyncFormat.key($0))"] == nil
            }
            guard !extra.isEmpty else { continue }
            let visible = try await backend.versions(of: extra.map(SyncFormat.key).sorted(), in: table)
            candidates[table, default: []] += extra.filter { visible[SyncFormat.key($0)] == nil }
        }
        var used = Set(transactions.map(\.id)).union(contributions.map(\.id))
        for table in [SyncTable.transactions, .contributions] {
            for id in candidates[table] ?? [] {
                if let new = derived[id], used.insert(new).inserted {
                    map[id] = new
                } else {
                    map[id] = fresh(id)
                }
            }
        }

        // The account may hold a new ID already, because another device booked
        // that day or repaired the same entry: then its row counts.
        var held: [String] = []
        for (table, ids) in candidates {
            let new = ids.compactMap { map[$0] }.map(SyncFormat.key).sorted()
            held += try await backend.versions(of: new, in: table).keys.map { "\(table.rawValue)/\($0)" }
        }
        let shared = try await backend.sharedHouseholdIDs().contains(household)
        // A paused area shows no rows, which would pass for the proof above.
        // The counter refuses then, before anything here is changed.
        _ = try await backend.sequence(of: household)

        if shared {
            let current = mapping.rows(for: group)
            for (fingerprintKey, synced) in known.fingerprints {
                let parts = fingerprintKey.split(separator: "/").map(String.init)
                guard parts.count == 2, let table = SyncTable(rawValue: parts[0]) else { continue }
                if let row = current[table]?[parts[1]] {
                    // As old as can be, so any change by someone else wins.
                    if Self.fingerprint(row) != synced {
                        known.changedAt = (known.changedAt ?? [:])
                            .merging([fingerprintKey: .distantPast]) { _, new in new }
                    }
                } else {
                    known.fingerprints[fingerprintKey] = nil
                    known.changedAt?[fingerprintKey] = nil
                }
            }
            known.allowedDeletions = nil
        }
        // Older than whatever is there: the upload gives way to the account's
        // row. Noted before the IDs change, so an interrupted run keeps it.
        for fingerprintKey in held {
            known.fingerprints[fingerprintKey] = ""
            known.versions = (known.versions ?? [:])
                .merging([fingerprintKey: "1970-01-01T00:00:00Z"]) { _, new in new }
            known.changedAt = (known.changedAt ?? [:])
                .merging([fingerprintKey: .distantPast]) { _, new in new }
        }
        // From the start, so what is missing or newer there arrives.
        if shared || !held.isEmpty { known.cursor = 0 }

        // Noted first: going back to the other account finds the way again.
        try origins.record(map, account: account)
        state.households[key] = known
        try saveState(state)
        do {
            try AccountCopy.apply(
                map, groups: [group], transactions: transactions, contributions: contributions,
                in: context, defaults: .standard
            )
        } catch {
            context.rollback()
            throw error
        }
    }
}
