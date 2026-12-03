import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func status(_ used: Decimal, limit: Decimal, green: Double = 0.7, orange: Double = 1.0) -> MonthlyBudgetStatus {
        MonthlyBudgetStatus.resolve(used: used, limit: limit, greenThreshold: green, orangeThreshold: orange)
    }

    @Test func monthlyStatusWithoutLimitIsNeutral() {
        #expect(status(0, limit: 0) == .noLimit)
        #expect(status(250, limit: 0) == .noLimit)
        #expect(status(-5, limit: -10) == .noLimit)
    }

    @Test func monthlyStatusExactlyAtLimitIsExhaustedNotExceeded() {
        #expect(status(100, limit: 100) == .exhausted)
        #expect(status(100.01, limit: 100) == .exceeded)
        #expect(status(99, limit: 100) == .warning)
    }

    @Test func monthlyStatusFollowsThresholds() {
        #expect(status(50, limit: 100) == .green)
        #expect(status(70, limit: 100, orange: 0.9) == .orange)
        #expect(status(90, limit: 100, orange: 0.9) == .warning)
    }

    @Test func monthlyStatusSurvivesSwappedThresholds() {
        // Grün über Orange darf nicht abstürzen (z. B. durch Sync).
        #expect(status(50, limit: 100, green: 0.9, orange: 0.5) == .green)
        #expect(status(95, limit: 100, green: 0.9, orange: 0.5) == .warning)
        #expect(status(10, limit: 100, green: -1, orange: -2) == .warning)
    }
}
