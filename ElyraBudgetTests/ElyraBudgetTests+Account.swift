import AuthenticationServices
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
@MainActor
extension ElyraBudgetTests {
    @Test func onlyCancellingAtAppleStopsTheDeletion() async throws {
        struct Offline: Error {}
        let withoutApple = try await AppleRevocation.run(
            usesApple: false,
            code: { Issue.record("Must not ask Apple"); return "" },
            revoke: { _ in }
        )
        #expect(withoutApple == .notNeeded)

        var sent: [String] = []
        let revoked = try await AppleRevocation.run(usesApple: true, code: { "abc" }, revoke: { sent.append($0) })
        #expect(revoked == .revoked && sent == ["abc"])

        let failed = try await AppleRevocation.run(usesApple: true, code: { "abc" }, revoke: { _ in throw Offline() })
        #expect(failed == .failed)

        await #expect(throws: ASAuthorizationError.self) {
            try await AppleRevocation.run(
                usesApple: true,
                code: { throw ASAuthorizationError(.canceled) },
                revoke: { _ in }
            )
        }
    }

    @Test func theAccountGoesBeforeItsFilesAndNothingGoesIfItFails() async throws {
        struct Failure: Error {}
        let first = UUID()
        let second = UUID()

        var steps: [String] = []
        try await AccountDeletion.run(
            households: { steps.append("read"); return [first, second] },
            deleteAccount: { steps.append("account") },
            deleteFiles: { steps.append("files \($0 == first ? 1 : 2)") },
            finish: { steps.append("finish") }
        )
        #expect(steps == ["read", "account", "files 1", "files 2", "finish"])

        // The account cannot be deleted: not a single file is touched.
        var touched = false
        await #expect(throws: Failure.self) {
            try await AccountDeletion.run(
                households: { [first] },
                deleteAccount: { throw Failure() },
                deleteFiles: { _ in touched = true },
                finish: { touched = true }
            )
        }
        #expect(!touched)

        // A file that stays does not undo the deletion, and the server keeps
        // its note: it is not told that all is done.
        var finished = false
        var attempted: [UUID] = []
        try await AccountDeletion.run(
            households: { [first, second] },
            deleteAccount: {},
            deleteFiles: { id in
                attempted.append(id)
                if id == first { throw Failure() }
            },
            finish: { finished = true }
        )
        #expect(attempted == [first, second] && !finished)

        // Nothing to clean up on the server is not an error either.
        try await AccountDeletion.run(
            households: { [first] },
            deleteAccount: {},
            deleteFiles: { _ in },
            finish: { throw Failure() }
        )
    }

    @Test func signOutTextsDoNotMentionICloud() {
        #expect(!AccountView.signedOutHint.contains("iCloud"))
        #expect(!AccountView.signOutAlertText.contains("iCloud"))
    }

    @Test func switchedAndSignedOutIsSaidClearly() {
        func hint(
            _ stage: SwitchStage = .transition,
            completed: Bool = true,
            iCloudEnded: Bool = true,
            restart: Bool = false,
            signedOut: Bool = false
        ) -> AccountSwitchHint {
            AccountSwitchHint(
                stage: stage, completed: completed, iCloudEnded: iCloudEnded,
                waitsForRestart: restart, isSignedOut: signedOut
            )
        }
        #expect(hint(signedOut: true) == .signedOut)
        // Also once no switch is announced any more.
        #expect(hint(.off, signedOut: true) == .signedOut)
        #expect(hint() == .none)
        #expect(hint(restart: true, signedOut: true) == .restart)
        // Account deleted: iCloud stays off, and the assistant is back.
        #expect(hint(completed: false) == .pending("Nichts wird abgeglichen – neu auf ein Konto umstellen"))
        #expect(hint(completed: false, iCloudEnded: false) == .pending("Jetzt auf das neue Konto umstellen"))
        #expect(hint(.off, completed: false, iCloudEnded: false) == .none)
    }

    @Test func accountPageFollowsSignInAndSwitch() {
        #expect(AccountPageState(isSignedIn: false, isSwitched: false) == .signedOut)
        #expect(AccountPageState(isSignedIn: false, isSwitched: true) == .signedOutAfterSwitch)
        #expect(AccountPageState(isSignedIn: true, isSwitched: false) == .notSwitched)
        #expect(AccountPageState(isSignedIn: true, isSwitched: true) == .syncing)
        #expect(AccountPageState.syncing.summary(email: "a@example.com") == "a@example.com")
        #expect(AccountPageState.syncing.summary(email: nil) == "Mit Apple angemeldet")
    }

    @Test func appleSignInNonceIsRandomAndHashedWithSHA256() {
        #expect(AccountService.makeNonce().count == 64)
        #expect(AccountService.makeNonce() != AccountService.makeNonce())
        #expect(
            AccountService.sha256("abc")
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }
}
#endif

#if ACCOUNT
extension ElyraBudgetTests {
    @Test func invitationCodesAreReadableAndHashedLikeTheDatabase() {
        let code = HouseholdInvitation.makeCode()
        #expect(code.count == 14)
        #expect(HouseholdInvitation.normalize(code).count == 12)
        #expect(!code.contains("0") && !code.contains("O"))
        #expect(HouseholdInvitation.makeCode() != code)
        #expect(
            HouseholdInvitation.hash(" abcd-efgh jklm ")
                == HouseholdInvitation.hash("ABCDEFGHJKLM")
        )
        #expect(HouseholdInvitation.hash("ABCDEFGHJKLM").count == 64)
    }

    @Test @MainActor func sharingTextsAreReadable() {
        let text = AccountSharingText.invitation(area: "Haushalt", code: "ABCD-EFGH-JKLM")
        #expect(text.contains("Haushalt") && text.contains("ABCD-EFGH-JKLM"))
        #expect(AccountSharingText.problem("new row violates row-level security policy") == "Einladen kann nur, wer den Bereich verwaltet.")
        #expect(AccountSharingText.problem("invitation invalid or expired").hasPrefix("Der Code stimmt nicht"))
        #expect(AccountSharingText.problem("Keine Verbindung") == "Keine Verbindung")
    }

    @Test @MainActor func personalAreaKeepsItsNameAndStaysTheOnlyOne() {
        let personal = BudgetGroup(name: "Persönlich")
        let home = BudgetGroup(name: "Haushalt")
        let both = [personal, home]

        #expect(BudgetGroup.keepsName(personal, among: both))
        #expect(!BudgetGroup.keepsName(home, among: both))
        #expect(!BudgetGroup.keepsName(nil, among: both))
        #expect(BudgetGroup.isNameTaken("persönlich", for: home, among: both))
        #expect(BudgetGroup.isNameTaken("Persönlich", for: nil, among: both))
        #expect(!BudgetGroup.isNameTaken("Persönlich", for: personal, among: both))
        #expect(!BudgetGroup.isNameTaken("Persönlich", for: nil, among: [home]))

        // Two of them, for example after a sync: both can be renamed.
        let second = BudgetGroup(name: "Persönlich")
        #expect(!BudgetGroup.keepsName(personal, among: [personal, second]))
    }

    @Test @MainActor func onlyThePersonalAreaStaysPrivate() {
        #expect(BudgetGroup(name: "Persönlich").isPersonal)
        #expect(BudgetGroup(name: " persönlich ").isPersonal)
        #expect(!BudgetGroup(name: "Haushalt").isPersonal)
        #expect(!BudgetGroup(name: "Persönliche Ausgaben").isPersonal)
    }

    @Test func personalAreaIsNeverInvitedTo() async throws {
        let personal = BudgetGroup(name: "Persönlich")
        let home = BudgetGroup(name: "Haushalt")
        let archived = BudgetGroup(name: "Alt")
        archived.isArchived = true
        #expect(!AccountService.canInvite(to: personal))
        #expect(AccountService.canInvite(to: home))
        #expect(!AccountService.canInvite(to: archived))

        // The service itself refuses, before anything is synced or created.
        let container = try ModelContainer(
            for: Schema([BudgetGroup.self, BudgetGroupMonthlyAllocation.self, Budget.self, Transaction.self,
                         FixedCost.self, SavingsGoal.self, SavingsContribution.self]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let account = AccountService()
        let code = await account.invite(to: personal, context: container.mainContext)
        #expect(code == nil)
        #expect(account.errorMessage == AccountService.personalAreaNotShareable)
    }

    @Test func anotherAccountAsksBeforeTakingTheDeviceData() throws {
        // Another account, data here, an earlier account synced: ask.
        #expect(AccountTakeover.isNeeded(switched: true, otherAccountSynced: true, hasSyncMemory: false, hasLocalData: true))
        // The same account again, an empty device, a first sign-in, no switch: no question.
        #expect(!AccountTakeover.isNeeded(switched: true, otherAccountSynced: true, hasSyncMemory: true, hasLocalData: true))
        #expect(!AccountTakeover.isNeeded(switched: true, otherAccountSynced: true, hasSyncMemory: false, hasLocalData: false))
        #expect(!AccountTakeover.isNeeded(switched: true, otherAccountSynced: false, hasSyncMemory: false, hasLocalData: true))
        #expect(!AccountTakeover.isNeeded(switched: false, otherAccountSynced: true, hasSyncMemory: false, hasLocalData: true))

        let name = "Takeover-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let container = try ModelContainer(
            for: Schema([BudgetGroup.self, BudgetGroupMonthlyAllocation.self, Budget.self, Transaction.self,
                         FixedCost.self, SavingsGoal.self, SavingsContribution.self]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        context.insert(Transaction(title: "A", amount: 10, group: group))
        try context.save()
        defaults.set(true, forKey: SwitchStage.completedKey)

        let user = UUID()
        #expect(AccountTakeover.holdsSync(user: user, context: context, defaults: defaults, hasSyncMemory: false, otherAccountSynced: true))
        #expect(AccountTakeover.isPending(for: user, defaults: defaults))
        // Stays held until answered.
        #expect(AccountTakeover.holdsSync(user: user, context: context, defaults: defaults, hasSyncMemory: false, otherAccountSynced: true))
        var remembered = false
        try AccountTakeover.keepData(context, user: user, foreign: [], defaults: defaults) { remembered = true }
        #expect(!AccountTakeover.isPending(for: user, defaults: defaults))
        // The answer is final: with the account remembered, the next sync does not ask again.
        #expect(remembered)
        #expect(!AccountTakeover.holdsSync(user: user, context: context, defaults: defaults, hasSyncMemory: remembered, otherAccountSynced: true))

        // Resetting empties the device and ends the question.
        _ = AccountTakeover.holdsSync(user: user, context: context, defaults: defaults, hasSyncMemory: false, otherAccountSynced: true)
        try AccountTakeover.resetDevice(context, defaults: defaults)
        #expect(!AccountTakeover.hasLocalData(context))
        #expect(try context.fetch(FetchDescriptor<BudgetGroup>()).isEmpty)
        #expect(!AccountTakeover.isPending(for: user, defaults: defaults))
    }

    @Test func englishServerTextsBecomeGerman() {
        #expect(ServerMessage.german("new row violates row-level security policy") == "Dafür fehlt die Berechtigung.")
        #expect(ServerMessage.german("Token has expired or is invalid").hasPrefix("Der Code stimmt nicht"))
        #expect(ServerMessage.german("Email rate limit exceeded").hasPrefix("Zu viele Versuche"))
        // Unknown English text gets the German fallback.
        #expect(ServerMessage.german("The request could not be completed") == ServerMessage.fallback)
        // German text stays as it is.
        #expect(ServerMessage.german("Keine Verbindung zum Internet.") == "Keine Verbindung zum Internet.")
        #expect(ServerMessage.german("Der Server ist nicht erreichbar.") == "Der Server ist nicht erreichbar.")
    }

    @Test func backupImportNoteFollowsTheSwitch() {
        #expect(BackupImportNote.text(switchedToAccount: false).contains("iCloud-Daten werden nicht gelöscht"))
        let switched = BackupImportNote.text(switchedToAccount: true)
        #expect(!switched.contains("iCloud"))
        #expect(switched.contains("Konto"))
    }
}
#endif
