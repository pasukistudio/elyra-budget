import Testing
@testable import ElyraBudget

#if DEBUG
@MainActor
extension ElyraBudgetTests {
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
