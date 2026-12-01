import Testing
@testable import ElyraBudget

#if DEBUG
@MainActor
extension ElyraBudgetTests {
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

#if DEBUG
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
        #expect(AccountSharingText.problem("new row violates row-level security policy") == "Einladen kann nur, wer den Bereich angelegt hat.")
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
}
#endif
