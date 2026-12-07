import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func signedOutIntroNamesTheAccountOnce() {
        let parts = AccountView.signedOutIntro.components(separatedBy: "Mit einem Konto")
        #expect(parts.count == 2)
    }
}
