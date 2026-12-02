#if ACCOUNT
import Foundation
import SwiftData

/// Compares this device with the server around the transfer.
@MainActor
struct MigrationCheck {
    struct LocalOnly: Equatable, Identifiable {
        /// "table/rowKey", as the sync state knows it.
        var id: String
        var title: String
        var date: Date?
        var amount: Decimal?
        /// The account already holds this automatic booking under another ID,
        /// for example because both devices booked it themselves.
        var isDuplicate = false
    }

    struct Counts: Equatable {
        var budgets = 0
        var transactions = 0
        var fixedCosts = 0
        var savingsGoals = 0
        /// Entries taken off this device in favour of the account.
        var removed = 0
    }

    struct Verification: Equatable {
        var counts = Counts()
        var problems: [String] = []
    }

    let context: ModelContext
    let backend: any SyncBackend

    private var mapping: SyncMapping { SyncMapping(context: context) }

    /// Entries this device has and the account does not, in areas that already
    /// exist there. They may have been deleted elsewhere, so the user decides.
    func localOnly(state: SyncState) async throws -> [LocalOnly] {
        let remote = Set(try await backend.householdIDs())
        var result: [LocalOnly] = []
        for group in try mapping.groups()
        where remote.contains(group.id) && state.households[SyncFormat.key(group.id)] == nil {
            let local = mapping.rows(for: group)
            let upTo = try await backend.sequence(of: group.id)
            var missing: [(table: SyncTable, rowKey: String, row: SyncRow)] = []
            var booked: Set<String> = []
            for table in SyncTable.allCases where table != .households {
                let rows = try await backend.rows(table, household: group.id, after: 0, upTo: upTo)
                let server = Set(rows.compactMap { $0.string("id") })
                for row in rows where !row.isDeleted {
                    booked.formUnion(Self.occurrences(row, table: table))
                }
                for (rowKey, row) in local[table] ?? [:] where !server.contains(rowKey) {
                    missing.append((table, rowKey, row))
                }
            }

            var duplicates: Set<String> = []
            for entry in missing where !booked.isDisjoint(with: Self.occurrences(entry.row, table: entry.table)) {
                duplicates.insert("\(entry.table.rawValue)/\(entry.rowKey)")
                // The savings movements of a duplicate booking go with it.
                guard entry.table == .transactions else { continue }
                for field in ["savings_contribution_id", "round_up_contribution_id"] {
                    guard let linked = entry.row.string(field) else { continue }
                    duplicates.insert("\(SyncTable.contributions.rawValue)/\(linked)")
                }
            }

            result += missing.map { entry in
                let id = "\(entry.table.rawValue)/\(entry.rowKey)"
                return LocalOnly(
                    id: id,
                    title: "\(Self.label(entry.table)): \(Self.name(entry.row)) (\(group.name))",
                    date: SyncFormat.date(fromTimestamp: entry.row.string("booked_at"))
                        ?? SyncFormat.date(fromDay: entry.row.string("month")),
                    amount: entry.row.decimal("amount"),
                    isDuplicate: duplicates.contains(id)
                )
            }
        }
        return result.sorted { ($0.title, $0.date ?? .distantPast) < ($1.title, $1.date ?? .distantPast) }
    }

    /// Removes the given "table/rowKey" entries from this device only. Fixed
    /// costs and savings goals are not told to skip anything.
    func removeLocally(_ keys: Set<String>) throws -> Int {
        var removed = 0
        for group in try mapping.groups() {
            let local = mapping.rows(for: group)
            // Dependent rows first.
            for table in SyncTable.allCases.reversed() where table != .households {
                for rowKey in (local[table] ?? [:]).keys where keys.contains("\(table.rawValue)/\(rowKey)") {
                    try mapping.delete(rowKey: rowKey, table: table, household: group.id)
                    removed += 1
                }
            }
        }
        try context.save()
        return removed
    }

    /// What an automatic booking stands for. One due date is booked only once.
    private static func occurrences(_ row: SyncRow, table: SyncTable) -> [String] {
        switch table {
        case .transactions:
            return [("fixed_cost_id", "fixed_cost_occurrence_date"), ("savings_goal_id", "savings_goal_occurrence_date")]
                .compactMap { source, day in
                    guard let id = row.string(source), let date = row.string(day) else { return nil }
                    return "booking|\(source)|\(id)|\(date)"
                }
        case .contributions:
            guard row.bool("automatic") == true,
                  let goal = row.string("savings_goal_id"),
                  let date = row.string("occurrence_date") else { return [] }
            // Saving up and paying out of the goal may fall on the same day.
            let direction = (row.decimal("amount") ?? 0) < 0 ? "out" : "in"
            return ["contribution|\(goal)|\(date)|\(direction)"]
        default:
            return []
        }
    }

    /// Everything on this device must be on the server with the same amounts.
    func verify(held: Set<String>) async throws -> Verification {
        var result = Verification()
        let remote = Set(try await backend.householdIDs())
        for group in try mapping.groups() {
            guard remote.contains(group.id) else {
                result.problems.append("„\(group.name)“ ist nicht angekommen.")
                continue
            }
            let local = mapping.rows(for: group)
            let upTo = try await backend.sequence(of: group.id)
            for table in SyncTable.allCases where table != .households {
                let expected = (local[table] ?? [:]).filter { !held.contains("\(table.rawValue)/\($0.key)") }
                let server = Dictionary(
                    try await backend.rows(table, household: group.id, after: 0, upTo: upTo)
                        .filter { !$0.isDeleted }
                        .compactMap { row in row.string("id").map { ($0, row) } },
                    uniquingKeysWith: { _, last in last }
                )
                let missing = expected.keys.filter { server[$0] == nil }.count
                if missing > 0 {
                    result.problems.append("„\(group.name)“: \(missing) × \(Self.label(table)) fehlt auf dem Server.")
                } else if table == .transactions || table == .contributions {
                    let here = expected.values.reduce(Decimal(0)) { $0 + ($1.decimal("amount") ?? 0) }
                    let there = expected.keys.reduce(Decimal(0)) { $0 + (server[$1]?.decimal("amount") ?? 0) }
                    if here != there {
                        result.problems.append("„\(group.name)“: Die Summe bei \(Self.label(table)) stimmt nicht.")
                    }
                }
                let arrived = expected.count - missing
                switch table {
                case .budgets: result.counts.budgets += arrived
                case .transactions: result.counts.transactions += arrived
                case .fixedCosts: result.counts.fixedCosts += arrived
                case .savingsGoals: result.counts.savingsGoals += arrived
                case .households, .contributions, .allocations: break
                }
            }
        }
        return result
    }

    private static func label(_ table: SyncTable) -> String {
        switch table {
        case .households: return "Bereich"
        case .budgets: return "Budget"
        case .fixedCosts: return "Fixkosten"
        case .savingsGoals: return "Sparziel"
        case .transactions: return "Buchung"
        case .contributions: return "Sparbeitrag"
        case .allocations: return "Monatsbudget"
        }
    }

    private static func name(_ row: SyncRow) -> String {
        let text = row.string("title") ?? row.string("name")
        if let text, !text.isEmpty { return text }
        return row.decimal("amount")?.formatted() ?? "ohne Namen"
    }
}
#endif
