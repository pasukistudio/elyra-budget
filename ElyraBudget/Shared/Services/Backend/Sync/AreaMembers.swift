import Foundation
import Supabase
import SwiftData

struct AreaMember: Identifiable, Equatable {
    let id: UUID
    var name: String
    var isOwner: Bool
    var isMe: Bool
    var joined: Date?

    var title: String {
        let base = name.isEmpty ? String(localized: "Ohne Namen") : name
        return isMe ? String(localized: "\(base) (du)") : base
    }
}

enum AreaMemberError: Error, LocalizedError {
    case notRemoved
    case notSynced

    var errorDescription: String? {
        switch self {
        case .notRemoved:
            String(localized: "Das hat nicht geklappt. Entfernen kann nur, wer den Bereich verwaltet.")
        case .notSynced:
            String(localized: "Deine Änderungen konnten noch nicht gesendet werden. Prüfe die Internetverbindung und versuche es noch einmal. Der Bereich bleibt, wie er ist.")
        }
    }
}

/// Who shares an area, and how to end it.
@MainActor
enum AreaMembers {
    private static var client: SupabaseClient { BackendClient.shared }

    /// Leaves an area. What is still unsent goes first, and the area is only
    /// left when that worked, because afterwards the access is gone.
    static func leave(
        _ member: UUID,
        area household: UUID,
        sync: () async -> Bool,
        remove: (UUID, UUID) async throws -> Void
    ) async throws {
        guard await sync() else { throw AreaMemberError.notSynced }
        try await remove(member, household)
    }

    /// Empty for an area the account does not have yet.
    static func list(of household: UUID) async throws -> [AreaMember] {
        let me = try await client.auth.session.user.id
        let rows: [SyncRow] = try await client.from("household_members")
            .select("user_id, role, created_at")
            .eq("household_id", value: SyncFormat.key(household))
            .order("created_at")
            .execute()
            .value
        guard !rows.isEmpty else { return [] }
        let profiles: [SyncRow] = try await client.from("profiles")
            .select("id, display_name")
            .in("id", values: rows.compactMap { $0.string("user_id") })
            .execute()
            .value
        return members(rows: rows, profiles: profiles, me: me)
    }

    nonisolated static func members(rows: [SyncRow], profiles: [SyncRow], me: UUID) -> [AreaMember] {
        var names: [UUID: String] = [:]
        for profile in profiles {
            if let id = profile.uuid("id") { names[id] = profile.string("display_name") }
        }
        return rows.compactMap { row in
            guard let id = row.uuid("user_id") else { return nil }
            return AreaMember(
                id: id,
                name: names[id] ?? "",
                isOwner: row.string("role") == "owner",
                isMe: id == me,
                joined: SyncFormat.date(fromTimestamp: row.string("created_at"))
            )
        }
    }

    /// Removes someone else, or oneself when leaving.
    static func remove(_ user: UUID, from household: UUID) async throws {
        // The access rules refuse silently, so ask what was deleted.
        let removed: [SyncRow] = try await client.from("household_members")
            .delete()
            .eq("household_id", value: SyncFormat.key(household))
            .eq("user_id", value: SyncFormat.key(user))
            .select("user_id")
            .execute()
            .value
        if removed.isEmpty { throw AreaMemberError.notRemoved }
    }

    /// Takes an area off this device after leaving it. Nothing is deleted in
    /// the account, and joining again later fetches it anew.
    static func forget(
        _ group: BudgetGroup,
        context: ModelContext,
        loadState: () -> SyncState,
        saveState: (SyncState) throws -> Void
    ) throws {
        let key = SyncFormat.key(group.id)
        // Without the memory of the last sync nothing counts as deleted here.
        var state = loadState()
        state.households[key] = nil
        try saveState(state)
        try SwiftDataBudgetGroupRepository(modelContext: context).delete(group)
        if try context.fetchCount(FetchDescriptor<BudgetGroup>()) == 0 {
            context.insert(BudgetGroup.personal())
            try context.save()
        }
    }
}
