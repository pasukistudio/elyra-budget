#if ACCOUNT
import Foundation
import SwiftData

/// How one person sorts and archives an area. It is the choice of the person,
/// not of the area: the same area can sit at another place or be archived for
/// someone else. It follows the person to all their devices.
struct AreaPref: Codable, Equatable {
    var sortOrder: Int
    var isArchived: Bool

    static let unset = AreaPref(sortOrder: 0, isArchived: false)

    init(sortOrder: Int, isArchived: Bool) {
        self.sortOrder = sortOrder
        self.isArchived = isArchived
    }

    init(_ group: BudgetGroup) {
        self.init(sortOrder: group.sortOrder, isArchived: group.isArchived)
    }

    init?(_ row: SyncRow) {
        guard let sortOrder = row.int("sort_order"), let isArchived = row.bool("is_archived") else { return nil }
        self.init(sortOrder: sortOrder, isArchived: isArchived)
    }

    var columns: SyncRow {
        ["sort_order": .int(sortOrder), "is_archived": .bool(isArchived)]
    }
}

extension SyncEngine {
    /// After a server without the table has said so, this long no new request.
    private static var areaPrefsPause: TimeInterval { 3_600 }

    /// A change made here since the last sync wins; otherwise the account's
    /// value is taken, also at the first contact. Standard values are never the
    /// first thing uploaded, so a new device does not replace what another
    /// device of the account has chosen. A server without the table leaves
    /// everything as it is on this device.
    func syncAreaPrefs(remote: [UUID], state: inout SyncState) async throws {
        if let retry = state.areaPrefsRetry, now() < retry { return }
        guard let rows = try await backend.areaPrefs() else {
            state.areaPrefsRetry = now().addingTimeInterval(Self.areaPrefsPause)
            try saveState(state)
            return
        }
        state.areaPrefsRetry = nil

        var theirs: [String: AreaPref] = [:]
        for row in rows {
            guard let household = row.uuid("household_id"), let pref = AreaPref(row) else { continue }
            theirs[SyncFormat.key(household)] = pref
        }

        // Read after the request, so a change made meanwhile is seen.
        var outgoing: [(key: String, pref: AreaPref)] = []
        var changed = false
        var known = state.areaPrefs ?? [:]
        for group in try SyncMapping(context: context).groups() {
            let key = SyncFormat.key(group.id)
            guard remote.contains(group.id),
                  let household = state.households[key], household.detached != true else { continue }
            let local = AreaPref(group)
            let last = known[key]
            let server = theirs[key]
            if let last, local != last {
                outgoing.append((key, local))
            } else if let server, server != last {
                if local != server {
                    group.sortOrder = server.sortOrder
                    group.isArchived = server.isArchived
                    changed = true
                }
                known[key] = server
            } else if server == nil, last == nil, local != .unset {
                outgoing.append((key, local))
            }
        }
        if changed { try context.save() }

        if !outgoing.isEmpty {
            let sent = outgoing.map { entry -> SyncRow in
                var row = entry.pref.columns
                row["household_id"] = .string(entry.key)
                return row
            }
            guard try await backend.saveAreaPrefs(sent) else {
                state.areaPrefsRetry = now().addingTimeInterval(Self.areaPrefsPause)
                try saveState(state)
                return
            }
            for entry in outgoing { known[entry.key] = entry.pref }
        }
        state.areaPrefs = known
        try saveState(state)
    }
}
#endif
