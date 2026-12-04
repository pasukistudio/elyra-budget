import Foundation
import Testing
@testable import ElyraBudget

extension ElyraBudgetTests {
    private struct OwnTextError: LocalizedError {
        var errorDescription: String? { "Die Sicherungsdatei ist ungültig." }
    }

    private struct TechnicalError: Error {}

    @Test func userFacingErrorsKeepOwnGermanTextAndHideTechnicalOnes() {
        #expect(
            UserFacingError.message(for: OwnTextError(), fallback: "Allgemein.")
                == "Die Sicherungsdatei ist ungültig."
        )
        #expect(
            UserFacingError.message(for: TechnicalError(), fallback: "Allgemein.") == "Allgemein."
        )
        let system = NSError(domain: "NSCocoaErrorDomain", code: 134060)
        #expect(UserFacingError.message(for: system, fallback: "Allgemein.") == "Allgemein.")
    }

    #if ACCOUNT
    @Test func englishTextsOfAnErrorBecomeGerman() {
        struct English: LocalizedError {
            var errorDescription: String? { "The request could not be completed" }
        }
        #expect(
            UserFacingError.message(for: English(), fallback: "Allgemein.") == ServerMessage.fallback
        )
    }
    #endif
}
