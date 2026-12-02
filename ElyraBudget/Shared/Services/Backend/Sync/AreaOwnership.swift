#if ACCOUNT
import Foundation
import Supabase
import SwiftData

/// What the signed-in person may do with an area in the account.
enum AccountAreaStatus: Equatable {
    case checking
    /// May delete it for everyone.
    case owner(others: Int)
    /// May only leave it.
    case member
    case notInAccount
    /// Signed out or offline.
    case unknown

    /// An empty list means the account does not give this area to the person.
    init(members: [AreaMember]) {
        guard let me = members.first(where: \.isMe) else {
            self = .notInAccount
            return
        }
        self = me.isOwner ? .owner(others: members.count - 1) : .member
    }
}

/// Deleting an area in the account and handing it to someone else.
@MainActor
enum AreaOwnership {
    private static var client: SupabaseClient { BackendClient.shared }

    static func status(of household: UUID) async -> AccountAreaStatus {
        do {
            _ = try await client.auth.session
            return AccountAreaStatus(members: try await AreaMembers.list(of: household))
        } catch {
            return .unknown
        }
    }

    /// Removes the area in the account. The copy on this device stays until the
    /// caller takes it away; it is marked so that no sync uploads it again.
    static func deleteInAccount(
        _ group: BudgetGroup,
        among all: [BudgetGroup],
        delete: (UUID) async throws -> Void,
        loadState: () -> SyncState,
        saveState: (SyncState) throws -> Void
    ) async throws {
        guard !BudgetGroup.isPermanent(group, among: all) else {
            throw BudgetGroupRepositoryError.personalAreaStays
        }
        let id = group.id
        try await delete(id)
        var state = loadState()
        state.households[SyncFormat.key(id), default: SyncState.Household()].detached = true
        try saveState(state)
    }

    static func deleteInAccount(_ group: BudgetGroup, context: ModelContext) async throws {
        let user = try await client.auth.session.user.id
        let store = SyncStateStore(user: user)
        let all = try context.fetch(FetchDescriptor<BudgetGroup>())
        // A sync running beside this would upload the area again.
        try await SyncCoordinator.shared.exclusively {
            try await deleteInAccount(
                group,
                among: all,
                delete: { household in
                    let parameters = ["household": SyncFormat.key(household)]
                    // Files are not removed with the database rows, and only
                    // members may remove them, so they go first.
                    let allowed: Bool = try await client
                        .rpc("can_delete_household", params: parameters)
                        .execute()
                        .value
                    guard allowed else { throw AreaOwnershipError.notAllowed }
                    try await SupabaseSyncBackend().deleteReceipts(of: household)
                    try await client.rpc("delete_household", params: parameters).execute()
                },
                loadState: store.load,
                saveState: store.save
            )
        }
    }

    static func handOver(_ household: UUID, to successor: UUID) async throws {
        try await client.rpc("transfer_household", params: [
            "household": SyncFormat.key(household),
            "successor": SyncFormat.key(successor)
        ]).execute()
    }
}

enum AreaOwnershipError: Error, LocalizedError {
    case notAllowed

    var errorDescription: String? {
        "Das darf nur, wer den Bereich verwaltet."
    }
}
#endif
