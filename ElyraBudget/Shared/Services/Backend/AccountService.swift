import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Supabase
import SwiftData
import os

/// What happens to "Sign in with Apple" when the account goes.
enum AppleRevocation: Equatable {
    case notNeeded
    case revoked
    /// The account is deleted anyway; the person is told how to end it.
    case failed

    static var manualHint: String { String(localized: "Dein Konto ist gelöscht. Die Anmeldung mit Apple ließ sich nicht widerrufen. Du kannst sie selbst beenden: Einstellungen > dein Name > Anmelden & Sicherheit > Mit Apple anmelden > Elyra Budget.") }

    /// Throws only if the person cancels, so that nothing gets deleted then.
    static func run(
        usesApple: Bool,
        code: () async throws -> String,
        revoke: (String) async throws -> Void
    ) async throws -> AppleRevocation {
        guard usesApple else { return .notNeeded }
        do {
            try await revoke(try await code())
            return .revoked
        } catch let error as ASAuthorizationError where error.code == .canceled {
            throw error
        } catch {
            AppLogger.persistence.error("Apple-Widerruf fehlgeschlagen: \(error.localizedDescription)")
            return .failed
        }
    }
}

/// The order in which an account goes. Files can only be removed through the
/// storage API, and that needs access to the folder. The account is the one
/// step that cannot be undone, so nothing is removed before it: if it fails,
/// everything is as before. Afterwards the database still lets the person
/// remove the files of the areas that went with the account (see
/// `supabase/design/delete-account.md`). A failure there is only logged: the
/// account is gone either way, and the server keeps a note of what is left.
///
/// If the call times out after the server deleted the account, a second try
/// no longer sees the areas (the memberships are gone). The areas found before
/// the first try are therefore remembered until the account is gone, or the
/// second try would report "all done" and the server would drop its note.
enum AccountDeletion {
    static func run(
        households: () async throws -> [UUID],
        remembered: () -> [UUID] = { [] },
        remember: ([UUID]) -> Void = { _ in },
        deleteAccount: () async throws -> Void,
        deleteFiles: (UUID) async throws -> Void,
        finish: () async throws -> Void
    ) async throws {
        var own = remembered()
        for household in try await households() where !own.contains(household) {
            own.append(household)
        }
        remember(own)
        try await deleteAccount()
        // Gone with the account; only an unclear end needs the list.
        remember([])
        var complete = true
        for household in own {
            do {
                try await deleteFiles(household)
            } catch {
                complete = false
                AppLogger.persistence.error("Belege konnten nicht entfernt werden: \(error.localizedDescription)")
            }
        }
        // Without this the server keeps its note, which is what is wanted when
        // something is left.
        guard complete else { return }
        do {
            try await finish()
        } catch {
            AppLogger.persistence.error("Merkzettel für Belege nicht abgeschlossen: \(error.localizedDescription)")
        }
    }
}

/// The server accepted the sign-in, but the device could not keep it (keychain).
/// The library only logs that, so without this check nothing happens on screen
/// and a second try with the same code ends in "wrong or expired".
struct SessionNotStored: LocalizedError {
    var errorDescription: String? {
        String(localized: "Die Anmeldung ließ sich auf diesem Gerät nicht speichern. Starte das Gerät neu und melde dich noch einmal an. Bei der Anmeldung per E-Mail brauchst du dann einen neuen Code.")
    }

    static func check(stored: Bool) throws {
        guard stored else { throw SessionNotStored() }
    }
}

/// Sign-in against the backend.
@MainActor
@Observable
final class AccountService {
    private(set) var email: String?
    private(set) var isSignedIn = false
    private(set) var isWorking = false
    var errorMessage: String?
    /// The server refused a new invitation for lack of Pro.
    var invitationNeedsPro = false

    private var nonce: String?
    private var client: SupabaseClient { BackendClient.shared }

    /// Follows the stored session until the calling task is cancelled.
    func observeSession() async {
        for await (_, session) in client.auth.authStateChanges {
            // The stored sign-in counts: offline is not signed out.
            let stored = session ?? client.auth.currentSession
            isSignedIn = client.auth.currentSession != nil
            if isSignedIn { AccountState.adoptAccountIfNew() }
            email = stored?.user.email
        }
    }

    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        let value = Self.makeNonce()
        nonce = value
        request.requestedScopes = [.email]
        request.nonce = Self.sha256(value)
    }

    func completeAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let error):
            // Closing the sheet is not an error worth showing.
            if (error as? ASAuthorizationError)?.code != .canceled {
                report(error)
            }
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken,
                  let token = String(data: data, encoding: .utf8),
                  let nonce else {
                errorMessage = String(localized: "Apple hat keine gültige Anmeldung geliefert.")
                return
            }
            await perform {
                try await client.auth.signInWithIdToken(
                    credentials: .init(provider: .apple, idToken: token, nonce: nonce)
                )
                try SessionNotStored.check(stored: client.auth.currentSession != nil)
            }
        }
    }

    func sendCode(to email: String) async -> Bool {
        await perform {
            try await client.auth.signInWithOTP(email: email)
        }
    }

    func verify(code: String, email: String) async {
        await perform {
            try await client.auth.verifyOTP(email: email, token: code, type: .email)
            try SessionNotStored.check(stored: client.auth.currentSession != nil)
        }
    }

    func signOut() async {
        let done = await perform {
            // Until the next sign-in the data is only on this device. Other
            // devices stay signed in; without a scope all would be signed out.
            try await client.auth.signOut(scope: .local)
        }
        // What the last sync said belongs to this account, not the next one.
        if done { SyncCoordinator.shared.forgetLastRun() }
    }

    static var personalAreaNotShareable: String { String(localized: "Der Bereich „Persönlich“ bleibt privat und lässt sich nicht teilen oder einladen.") }

    /// „Persönlich“ is never shared, and an archived area is not invited to.
    static func canInvite(to group: BudgetGroup, among all: [BudgetGroup]) -> Bool {
        !group.isPersonal(among: all) && !group.isArchived
    }

    /// Syncs first, so the area exists on the server.
    func invite(to group: BudgetGroup, context: ModelContext) async -> String? {
        var all = (try? context.fetch(FetchDescriptor<BudgetGroup>())) ?? []
        if !all.contains(where: { $0 === group }) { all.append(group) }
        guard Self.canInvite(to: group, among: all) else {
            errorMessage = Self.personalAreaNotShareable
            return nil
        }
        var code: String?
        var needsPro = false
        let household = group.id
        await perform {
            code = try await HouseholdInvitation.unlessProIsNeeded(
                create: {
                    try await HouseholdInvitation.afterUpload(
                        of: household,
                        sync: { await SyncCoordinator.shared.syncAndWait(context) },
                        households: { try await SupabaseSyncBackend().householdIDs() },
                        create: HouseholdInvitation.create(for:)
                    )
                },
                status: { try? await SharingStatus.fetch(household) },
                link: { await PurchaseLinker.shared.link(force: true) }
            )
            needsPro = code == nil && errorMessage == nil
        }
        invitationNeedsPro = needsPro
        return code
    }

    /// Withdraws the codes of an area that nobody has used.
    func revokeInvitations(of group: BudgetGroup) async -> Bool {
        let household = group.id
        return await perform {
            try await HouseholdInvitation.revokeUnused(for: household)
        }
    }

    func join(code: String, context: ModelContext) async -> Bool {
        let joined = await perform {
            try await Self.redeem(
                ownArea: { try await HouseholdInvitation.ownArea(of: code) },
                memberships: { try await SupabaseSyncBackend().householdIDs() },
                accept: { try await HouseholdInvitation.accept(code) },
                isHere: { id in
                    try context.fetchCount(FetchDescriptor<BudgetGroup>(predicate: #Predicate { $0.id == id })) > 0
                },
                memory: { SyncStateStore(user: try await client.auth.session.user.id) }
            )
        }
        if joined {
            await SyncCoordinator.shared.sync(context)
        }
        return joined
    }

    /// Redeems an invitation and drops what the sync remembers about that area:
    /// someone who was a member before gets it anew. No sync runs meanwhile.
    /// One running would write its older memory back, one starting in between
    /// would take the old memory for deletions made here.
    ///
    /// Someone who is a member and has the area here keeps the memory: without
    /// it the next sync would take the account's rows over unsent changes. The
    /// owner's own code (`ownArea`) is not redeemed, it is for someone else.
    static func redeem(
        ownArea: () async throws -> UUID?,
        memberships: () async throws -> [UUID],
        accept: () async throws -> UUID,
        isHere: (UUID) throws -> Bool,
        memory: () async throws -> SyncStateStore,
        coordinator: SyncCoordinator? = nil
    ) async throws {
        try await (coordinator ?? .shared).exclusively {
            let before = try await memberships()
            let household: UUID
            if let own = try await ownArea() {
                guard try !isHere(own) else { throw InvitationError.ownInvitation }
                household = own
            } else {
                household = try await accept()
                if before.contains(household), try isHere(household) { throw InvitationError.alreadyMember }
            }
            let store = try await memory()
            var state = store.load()
            state.households[SyncFormat.key(household)] = nil
            try store.save(state)
        }
    }

    /// Runs `work` with no sync beside it: none running, none starting. A sync
    /// still running while the account goes could write its memory again.
    static func withoutSync(
        coordinator: SyncCoordinator? = nil,
        defaults: UserDefaults = .standard,
        _ work: () async throws -> Void
    ) async throws {
        try await AutomaticSyncPause.during(defaults) {
            try await (coordinator ?? .shared).exclusively(work)
        }
    }

    /// Removes the account and its own data on the server. Data on this device
    /// stays. Shared areas pass to another member. `appleCode` signs in with
    /// Apple once more, which is needed to end that sign-in.
    func deleteAccount(appleCode: () async throws -> String) async {
        let revocation: AppleRevocation
        do {
            let identities = try await client.auth.session.user.identities ?? []
            revocation = try await AppleRevocation.run(
                usesApple: identities.contains { $0.provider == "apple" },
                code: appleCode,
                revoke: { code in
                    try await client.functions.invoke(
                        "revoke-apple",
                        options: FunctionInvokeOptions(body: [
                            "code": code,
                            "client_id": Bundle.main.bundleIdentifier ?? ""
                        ])
                    )
                }
            )
        } catch let error as ASAuthorizationError where error.code == .canceled {
            return
        } catch {
            report(error)
            return
        }
        let defaults = UserDefaults.standard
        let deleted = await perform { try await Self.withoutSync(defaults: defaults) {
            let user = try await client.auth.session.user.id
            let backend = SupabaseSyncBackend()
            let rememberedKey = "elyraBudget.account.deletionHouseholds.\(SyncFormat.key(user))"
            try await AccountDeletion.run(
                // Only read here: nothing on the server goes before the account does.
                households: backend.soleMemberHouseholds,
                remembered: {
                    (defaults.stringArray(forKey: rememberedKey) ?? []).compactMap(UUID.init(uuidString:))
                },
                remember: { list in
                    if list.isEmpty {
                        defaults.removeObject(forKey: rememberedKey)
                    } else {
                        defaults.set(list.map(SyncFormat.key), forKey: rememberedKey)
                    }
                },
                deleteAccount: {
                    try await client.rpc("delete_account").execute()
                    SyncStateStore(user: user).remove()
                    AccountState.forgetAccount()
                    SyncCoordinator.shared.forgetLastRun()
                },
                deleteFiles: backend.deleteReceipts(of:),
                finish: { try await client.rpc("finish_account_deletion").execute() }
            )
            // The server session is already gone with the account.
            try? await client.auth.signOut(scope: .local)
        } }
        if deleted, revocation == .failed {
            errorMessage = AppleRevocation.manualHint
        }
    }

    @discardableResult
    private func perform(_ operation: () async throws -> Void) async -> Bool {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await operation()
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func report(_ error: Error) {
        AppLogger.persistence.error("Anmeldung fehlgeschlagen: \(error.localizedDescription)")
        errorMessage = ServerMessage.german(error)
    }

    /// Random value that ties Apple's token to this sign-in attempt.
    static func makeNonce() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }
    }

    static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
