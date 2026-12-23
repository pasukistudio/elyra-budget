// The age check some places require (Declared Age Range).
//
// Nothing in the app depends on the age, so the answer is thrown away: no age
// data is kept or sent, and nothing is locked. Only that the question was
// answered is remembered.
import DeclaredAgeRange
import SwiftUI

enum AgeAssurance {
    static let answeredKey = "elyraBudget.ageAssurance.answered"

    /// Asks only where Apple reports that it is required. True once the person
    /// has answered; after a failure the next launch tries again.
    @MainActor
    static func askIfRequired(
        answered: Bool,
        isRequired: () async throws -> Bool,
        ask: () async throws -> Void
    ) async -> Bool {
        guard !answered else { return true }
        do {
            guard try await isRequired() else { return false }
            try await ask()
            return true
        } catch {
            return false
        }
    }
}

extension View {
    /// `ready`: nothing else is in the way of the system's sheet.
    @ViewBuilder
    func ageAssurance(ready: Bool) -> some View {
        // Whether it is required can be read from iOS 26.2 on.
        if #available(iOS 26.2, *) {
            modifier(AgeAssuranceModifier(ready: ready))
        } else {
            self
        }
    }
}

@available(iOS 26.2, *)
private struct AgeAssuranceModifier: ViewModifier {
    let ready: Bool

    @Environment(\.requestAgeRange) private var requestAgeRange
    @AppStorage(AgeAssurance.answeredKey) private var answered = false

    private var isDue: Bool {
        // Never during test runs.
        ready && !answered && AppRuntimeConfiguration.usesPersistentStore()
    }

    func body(content: Content) -> some View {
        content.task(id: isDue) {
            guard isDue else { return }
            // Let a sheet that is just closing finish first.
            try? await Task.sleep(for: .seconds(1))
            // Not over a payment's editor or an invitation.
            while PaymentInbox.shared.isBusy || InvitationInbox.shared.isBusy, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(600))
            }
            guard !Task.isCancelled else { return }
            answered = await AgeAssurance.askIfRequired(
                answered: answered,
                isRequired: { try await AgeRangeService.shared.isEligibleForAgeFeatures },
                // The ages the laws distinguish. The system may use its own.
                ask: { _ = try await requestAgeRange(ageGates: 13, 16, 18) }
            )
        }
    }
}
