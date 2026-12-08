import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
struct RatenAbgleichTests {
    private func plan(on device: FakeDevice) throws -> FixedCost {
        try device.fill()
        let group = try #require(device.all(BudgetGroup.self).first)
        let cost = FixedCost(
            title: "Sofa", amount: 100,
            anchorDate: Calendar.current.date(byAdding: .month, value: -1, to: .now)!,
            dayOfMonth: 1, group: group
        )
        cost.installmentTotal = 950
        cost.installmentPaidBeforeAmount = 200
        cost.installmentPaidBeforeCount = 2
        device.context.insert(cost)
        try device.context.save()
        return cost
    }

    private func received(on device: FakeDevice) throws -> [FixedCost] {
        try device.all(FixedCost.self).filter(\.isInstallment)
    }

    @Test func plansTravelInTheirOwnTable() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let cost = try plan(on: first)
        // Not offered in the app; the server would refuse the reference.
        try first.all(SavingsGoal.self).first?.fixedCost = cost
        try await first.sync()

        let key = SyncFormat.key(cost.id)
        #expect(server.tables[.installmentPlans]?[key]?.decimal("total_amount") == 950)
        #expect(server.tables[.fixedCosts]?[key] == nil)
        #expect(server.tables[.fixedCosts]?.count == 1)
        #expect(server.tables[.savingsGoals]?.values.first?.uuid("fixed_cost_id") == nil)

        let second = try FakeDevice(server: server)
        try await second.sync()
        let copy = try #require(received(on: second).first)
        #expect(copy.id == cost.id && copy.amount == 100)
        #expect(copy.installmentTotal == 950 && copy.installmentPaidBeforeAmount == 200)
        #expect(copy.installmentPaidBeforeCount == 2)

        // Nothing goes back and forth, and deleting arrives.
        let uploads = server.uploads
        try await second.sync()
        #expect(server.uploads == uploads)
        second.context.delete(copy)
        try await second.sync()
        try await first.sync()
        #expect(try received(on: first).isEmpty)
        #expect(try first.all(FixedCost.self).count == 1)
    }

    @Test func anAreaSyncedBeforeStillGetsThePlans() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        _ = try plan(on: first)
        try await first.sync()
        let second = try FakeDevice(server: server)
        try await second.sync()

        // As an app without plans leaves it: the cursor is past their rows.
        for cost in try received(on: second) { second.context.delete(cost) }
        try second.context.save()
        for key in second.state.households.keys {
            var known = try #require(second.state.households[key])
            known.hasPlans = nil
            known.fingerprints = known.fingerprints.filter { !$0.key.hasPrefix("installment_plans/") }
            second.state.households[key] = known
        }
        let report = try await second.sync()

        #expect(report.problems.isEmpty && report.deletedRemotely == 0)
        #expect(try received(on: second).count == 1)
        #expect(second.state.households.values.allSatisfy { $0.hasPlans == true })
    }

    @Test func aRateDeletedByAnOlderAppIsNotBookedAgain() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let cost = try plan(on: first)
        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [cost], savingsGoals: [], transactions: [], modelContext: first.context
        )
        try await first.sync()
        let rate = try #require(first.all(Transaction.self).first { $0.fixedCostID == cost.id })
        let date = try #require(rate.fixedCostOccurrenceDate)

        // An older app knows neither the plan nor to note the date.
        try await server.markDeleted([SyncFormat.key(rate.id)], in: .transactions)
        try await first.sync()

        #expect(!(try first.all(Transaction.self).contains { $0.id == rate.id }))
        #expect(SkippedOccurrences.contains(date, in: cost.skippedOccurrences))
        try await first.sync()
        let row = server.tables[.installmentPlans]?[SyncFormat.key(cost.id)]
        #expect(row?.string("skipped_occurrences")?.contains(SkippedOccurrences.key(for: date)) == true)
    }

    @Test func aServerWithoutThePlanTableStillSyncsTheRest() async throws {
        let server = FakeSyncServer()
        server.lacksPlans = true
        let first = try FakeDevice(server: server)
        _ = try plan(on: first)
        let report = try await first.sync()

        #expect(report.problems.isEmpty)
        #expect(server.tables[.transactions]?.count == 1)
        #expect(server.tables[.installmentPlans] == nil)

        // Once the table is there, the plan follows.
        server.lacksPlans = false
        try await first.sync()
        #expect(server.tables[.installmentPlans]?.count == 1)
    }
}
