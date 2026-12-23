import Foundation
import Supabase
import SwiftData

extension SyncBackend {
    /// For backends without the column; the app keeps what it has.
    func limitHistories() async throws -> [SyncRow]? { nil }

    func saveLimitHistory(_ history: String, budget: String) async throws {}
}

extension SyncEngine {
    /// After a server without the column has said so, this long no new request.
    private static var limitHistoryPause: TimeInterval { 3_600 }

    /// The limits of earlier months travel apart from the budget's other
    /// columns: a server without the column must not break their upload, and
    /// the history is joined, not replaced by whoever wrote last. Nothing is
    /// remembered about it. What this device knows and the server does not is
    /// seen again at every sync, so it also arrives if the column comes later.
    /// The answer only has budgets of the account, also of areas this very
    /// sync has uploaded.
    func syncLimitHistories(paused: Set<UUID>, state: inout SyncState) async throws {
        if let retry = state.limitHistoryRetry, now() < retry { return }
        guard let rows = try await backend.limitHistories() else {
            state.limitHistoryRetry = now().addingTimeInterval(Self.limitHistoryPause)
            try saveState(state)
            return
        }
        if state.limitHistoryRetry != nil {
            state.limitHistoryRetry = nil
            try saveState(state)
        }
        let theirs = Dictionary(
            rows.compactMap { row in row.string("id").map { ($0, row) } }, uniquingKeysWith: { _, last in last }
        )

        var outgoing: [(budget: String, history: String)] = []
        var changed = false
        for group in try SyncMapping(context: context).groups() where !paused.contains(group.id) {
            guard let household = state.households[SyncFormat.key(group.id)], household.detached != true else { continue }
            for budget in group.budgets ?? [] {
                let key = SyncFormat.key(budget.id)
                // Only while both sides have the same limit. A change still on
                // its way settles first, or two devices would keep correcting
                // each other.
                guard let row = theirs[key], let limit = row.decimal("spending_limit"),
                      limit == SwiftDataSavingsRepository.cents(budget.limit) else { continue }
                let server = row.string("limit_history") ?? ""
                var history = BudgetLimits.merged(server: server, local: budget.limitHistory)
                if let last = BudgetLimits.entries(in: history).last, last.limit != limit {
                    history = BudgetLimits.recording(
                        limit, instead: last.limit, month: BudgetLimits.monthNumber(now()), in: history
                    )
                }
                if budget.limitHistory != history {
                    budget.limitHistory = history
                    changed = true
                }
                if server != history { outgoing.append((key, history)) }
            }
        }
        if changed { try context.save() }
        for entry in outgoing {
            try await backend.saveLimitHistory(entry.history, budget: entry.budget)
        }
    }

    /// Sends the history of the budgets whose new limit is about to be
    /// uploaded, before the limit itself. The server's trigger counts the month
    /// in its own time zone: east of it, a change early on a first would become
    /// the limit of the month that just ended. With the history already naming
    /// the new limit, the trigger has nothing to add.
    func sendHistories(ofNewLimits budgets: [Budget], state: SyncState) async throws {
        let changed = budgets.filter { !$0.limitHistory.isEmpty }
        if changed.isEmpty { return }
        if let retry = state.limitHistoryRetry, now() < retry { return }
        guard let rows = try await backend.limitHistories() else { return }
        let theirs = Dictionary(
            rows.compactMap { row in row.string("id").map { ($0, row) } }, uniquingKeysWith: { _, last in last }
        )
        for budget in changed {
            let key = SyncFormat.key(budget.id)
            let limit = SwiftDataSavingsRepository.cents(budget.limit)
            guard let row = theirs[key], row.decimal("spending_limit") != limit else { continue }
            let server = row.string("limit_history") ?? ""
            var history = BudgetLimits.merged(server: server, local: budget.limitHistory)
            if let last = BudgetLimits.entries(in: history).last, last.limit != limit {
                // From the month this device noted the change in, also when it
                // is only uploaded later.
                let noted = BudgetLimits.entries(in: budget.limitHistory).last
                history = BudgetLimits.recording(
                    limit, instead: last.limit,
                    month: noted?.limit == limit ? noted?.from ?? 0 : BudgetLimits.monthNumber(now()),
                    in: history
                )
            }
            if server != history { try await backend.saveLimitHistory(history, budget: key) }
        }
    }
}

extension SupabaseSyncBackend {
    private static let limitHistoryColumn = "limit_history"

    func limitHistories() async throws -> [SyncRow]? {
        let pageSize = 1_000
        var result: [SyncRow] = []
        while true {
            let page: [SyncRow]
            do {
                page = try await BackendClient.shared.from(SyncTable.budgets.rawValue)
                    .select("id, spending_limit, \(Self.limitHistoryColumn)")
                    .order("id")
                    .range(from: result.count, to: result.count + pageSize - 1)
                    .execute()
                    .value
            } catch let error as PostgrestError where error.code == "42703" || error.code == "PGRST204" {
                return nil
            }
            result += page
            if page.count < pageSize { return result }
        }
    }

    func saveLimitHistory(_ history: String, budget: String) async throws {
        try await BackendClient.shared.from(SyncTable.budgets.rawValue)
            .update([Self.limitHistoryColumn: history], returning: .minimal)
            .eq("id", value: budget)
            .execute()
    }
}
