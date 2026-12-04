#if ACCOUNT
import CryptoKit
import Foundation
import Supabase

/// Invitation codes for sharing an area. Only the hash reaches the database.
enum HouseholdInvitation {
    /// No 0/O or 1/I, so the code can be read out loud.
    private static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    static func makeCode() -> String {
        var generator = SystemRandomNumberGenerator()
        let characters = (0..<12).map { _ in alphabet.randomElement(using: &generator)! }
        return stride(from: 0, to: 12, by: 4)
            .map { String(characters[$0..<$0 + 4]) }
            .joined(separator: "-")
    }

    /// Typing with or without dashes, spaces or capitals is accepted.
    static func normalize(_ code: String) -> String {
        code.uppercased().filter { alphabet.contains($0) }
    }

    /// Matches `encode(sha256(...), 'hex')` in `accept_invitation`.
    static func hash(_ code: String) -> String {
        SHA256.hash(data: Data(normalize(code).utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// Valid for seven days and one person. Only the owner may create one.
    static func create(for household: UUID) async throws -> String {
        let code = makeCode()
        try await BackendClient.shared.from("household_invitations")
            .insert(
                ["household_id": SyncFormat.key(household), "code_hash": hash(code)],
                returning: .minimal
            )
            .execute()
        return code
    }

    /// Withdraws every code of the area that nobody has used yet. Only the
    /// owner may; the table rules allow deleting. Used codes are told apart by
    /// `accepted_at`, as in `accept_invitation` (`accepted_by` is emptied when
    /// the person's account is deleted).
    static func revokeUnused(for household: UUID) async throws {
        try await BackendClient.shared.from("household_invitations")
            .delete()
            .eq("household_id", value: SyncFormat.key(household))
            .is("accepted_at", value: nil)
            .execute()
    }

    /// Creates the code only once the area is in the account. A sync that was
    /// already running, held back or failed for this area would otherwise
    /// leave a code for an area nobody can join yet.
    static func afterUpload(
        of household: UUID,
        sync: () async -> Void,
        households: () async throws -> [UUID],
        create: (UUID) async throws -> String
    ) async throws -> String {
        await sync()
        guard try await households().contains(household) else {
            throw InvitationError.notUploaded
        }
        return try await create(household)
    }

    /// Returns the area that was joined.
    @discardableResult
    static func accept(_ code: String) async throws -> UUID {
        try await BackendClient.shared
            .rpc("accept_invitation", params: ["code": normalize(code)])
            .execute()
            .value
    }
}
enum InvitationError: Error, LocalizedError, Equatable {
    case notUploaded

    var errorDescription: String? {
        "Der Bereich ist noch nicht in deinem Konto. Gleiche zuerst ab und versuche es danach erneut."
    }
}
#endif
