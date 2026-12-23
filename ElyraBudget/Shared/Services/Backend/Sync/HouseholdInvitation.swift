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
        do {
            try await BackendClient.shared.from("household_invitations")
                .insert(
                    ["household_id": SyncFormat.key(household), "code_hash": hash(code)],
                    returning: .minimal
                )
                .execute()
        } catch let error as PostgrestError where SupabaseSyncBackend.refuses(error) {
            throw SyncError.accessRefused(error.message)
        }
        return code
    }

    /// An owner without Pro is refused once the server checks it. That is no
    /// error to show but the occasion for the Pro page. The purchases are
    /// reported first: with a purchase the server did not know yet, the second
    /// try goes through. Nil means the server wants Pro.
    static func unlessProIsNeeded(
        create: () async throws -> String,
        status: () async -> SharingStatus?,
        link: () async -> Void
    ) async throws -> String? {
        do {
            return try await create()
        } catch let refusal as SyncError {
            guard case .accessRefused = refusal, await status()?.refusesInvitations() == true else { throw refusal }
            await link()
            do {
                return try await create()
            } catch let again as SyncError {
                guard case .accessRefused = again else { throw again }
                return nil
            }
        }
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

    /// The area behind a code that is still valid, if the signed-in account
    /// manages it: the access rules show invitations to the owner only.
    static func ownArea(of code: String) async throws -> UUID? {
        guard case .string(let now) = SyncFormat.timestamp(.now) else { return nil }
        let rows: [SyncRow] = try await BackendClient.shared.from("household_invitations")
            .select("household_id")
            .eq("code_hash", value: hash(code))
            .is("accepted_at", value: nil)
            .gt("expires_at", value: now)
            .execute()
            .value
        return rows.first?.uuid("household_id")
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
/// What an invitation says about the area before anyone joins.
struct InvitationPreview: Decodable, Equatable {
    var name: String
    var currency: String

    /// The name of the currency in the language of the app, with its symbol; a
    /// code this version does not know as it is.
    var currencyTitle: String {
        AppCurrency(rawValue: currency)?.title ?? currency
    }

    /// Decodes the answer of `invitation_preview`: a list with one row, or none.
    static func first(in data: Data) -> InvitationPreview? {
        (try? JSONDecoder().decode([InvitationPreview].self, from: data))?.first
    }
}

extension HouseholdInvitation {
    /// Name and currency of the area behind a code. Nil if the code is not
    /// valid, nobody is signed in, or the server does not offer the preview
    /// yet: joining works without it.
    static func preview(_ code: String) async -> InvitationPreview? {
        let data = try? await BackendClient.shared
            .rpc("invitation_preview", params: ["code": normalize(code)])
            .execute()
            .data
        return data.flatMap(InvitationPreview.first(in:))
    }
}

enum InvitationError: Error, LocalizedError, Equatable {
    case notUploaded
    /// The owner opened the invitation meant for someone else.
    case ownInvitation
    case alreadyMember

    var errorDescription: String? {
        switch self {
        case .notUploaded:
            String(localized: "Der Bereich ist noch nicht in deinem Konto. Gleiche zuerst ab und versuche es danach erneut.")
        case .ownInvitation:
            String(localized: "Diese Einladung ist von dir. Gib sie der Person, die beitreten soll; sie gilt weiter.")
        case .alreadyMember:
            String(localized: "Du bist schon in diesem Bereich.")
        }
    }
}
