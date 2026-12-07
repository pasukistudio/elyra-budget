import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// The page also appears after the account was deleted.
    @Test func welcomeBackDoesNotPromiseData() {
        #expect(!AccountRestoreView.intro.contains("umgestellt"))
        #expect(AccountRestoreView.intro.contains("neu anfangen"))
    }
}
