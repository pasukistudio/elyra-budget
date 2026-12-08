import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// An installment plan lives in a table of its own; switching accounts back
/// and forth keeps it once there too.
@MainActor
extension ElyraBudgetTests {
    @Test func switchingAccountsKeepsAnInstallmentPlanOnce() async throws {
        let w = try Wechsel()
        let group = BudgetGroup(name: "Persönlich")
        w.phone.context.insert(group)
        let cost = FixedCost(title: "Sofa", amount: 100, budget: nil, group: group)
        cost.installmentTotal = 1_000
        w.phone.context.insert(cost)
        try w.phone.context.save()
        try await w.sync()

        try await w.take(into: "b")
        try await w.take(into: "a")
        try await w.take(into: "b")

        for account in ["a", "b"] {
            #expect(try await w.live(account, .installmentPlans) == ["Sofa"])
            #expect(try await w.live(account, .fixedCosts) == [])
        }
        #expect(try w.phone.all(FixedCost.self).count == 1)
    }
}
