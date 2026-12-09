import Foundation
import Supabase
import SwiftData
import os

/// What the signed-in person may do with an area in the account.
enum AccountAreaStatus: Equatable {
    case checking
    /// May delete it for everyone.
    case owner(others: Int)
    /// May only leave it.
    case member
    case notInAccount
    /// Nobody is signed in on this device.
    case signedOut
    /// Signed in, but the account cannot be asked, for example offline.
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
        // The stored session, without asking the server: offline is not signed out.
        guard client.auth.currentSession != nil else { return .signedOut }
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
                    try await AreaDeletionOrder.run(
                        household,
                        deleteNoted: { _ in
                            do {
                                try await client.rpc("delete_household_noted", params: parameters).execute()
                                return true
                            } catch let error as PostgrestError where error.code == "PGRST202" {
                                // The server does not have it yet.
                                return false
                            }
                        },
                        mayDelete: { _ in
                            try await client.rpc("can_delete_household", params: parameters).execute().value
                        },
                        deleteFiles: SupabaseSyncBackend().deleteReceipts(of:),
                        deleteArea: { _ in
                            try await client.rpc("delete_household", params: parameters).execute()
                        },
                        finish: { _ in
                            try await client.rpc("finish_household_deletion", params: parameters).execute()
                        }
                    )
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

/// In which order an area and its receipt files go. Files can only be removed
/// through the storage API, and only by members.
///
/// A server with `delete_household_noted` (see
/// `supabase/design/delete-household.sql`) removes the area first and keeps a
/// note that still lets the person remove its files; nothing is gone before
/// the step that cannot be undone. An older server does not know it: then, as
/// before, the files go first, which leaves an area without receipts if the
/// deletion fails afterwards.
enum AreaDeletionOrder {
    static func run(
        _ household: UUID,
        deleteNoted: (UUID) async throws -> Bool,
        mayDelete: (UUID) async throws -> Bool,
        deleteFiles: (UUID) async throws -> Void,
        deleteArea: (UUID) async throws -> Void,
        finish: (UUID) async throws -> Void
    ) async throws {
        if try await deleteNoted(household) {
            do {
                try await deleteFiles(household)
                try await finish(household)
            } catch {
                // The area is gone either way; the note on the server names
                // the files that are left.
                AppLogger.persistence.error("Belege des Bereichs nicht entfernt: \(error.localizedDescription)")
            }
            return
        }
        guard try await mayDelete(household) else { throw AreaOwnershipError.notAllowed }
        try await deleteFiles(household)
        try await deleteArea(household)
    }
}

enum AreaOwnershipError: Error, LocalizedError {
    case notAllowed

    var errorDescription: String? {
        String(localized: "Das darf nur, wer den Bereich verwaltet.")
    }
}
