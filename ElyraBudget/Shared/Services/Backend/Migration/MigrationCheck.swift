#if DEBUG
import Foundation
import SwiftData

/// Compares this device with the server around the transfer. Reads only.
@MainActor
struct MigrationCheck {
    struct LocalOnly: Equatable, Identifiable {
        /// "table/rowKey", as the sync state knows it.
        var id: String
        var title: String
    }

    struct Counts: Equatable {
        var budgets = 0
        var transactions = 0
        var fixedCosts = 0
        var savingsGoals = 0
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
            for table in SyncTable.allCases where table != .households {
                let server = Set(
                    try await backend.rows(table, household: group.id, after: 0, upTo: upTo)
                        .compactMap { $0.string("id") }
                )
                for (rowKey, row) in local[table] ?? [:] where !server.contains(rowKey) {
                    result.append(LocalOnly(
                        id: "\(table.rawValue)/\(rowKey)",
                        title: "\(Self.label(table)): \(Self.name(row)) (\(group.name))"
                    ))
                }
            }
        }
        return result.sorted { $0.title < $1.title }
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
