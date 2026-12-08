import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
struct RatenSicherungTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    /// An area with a fixed cost, a plan, a booked rate and a special payment.
    private func fill(_ context: ModelContext) throws -> FixedCost {
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let budget = Budget(name: "Wohnen", limit: 500, group: group)
        context.insert(budget)
        context.insert(FixedCost(title: "Miete", amount: 800, budget: budget, group: group))
        let plan = FixedCost(title: "Sofa", amount: 100, budget: budget, group: group)
        plan.installmentTotal = 950
        plan.installmentPaidBeforeAmount = 200
        plan.installmentPaidBeforeCount = 2
        context.insert(plan)
        for date in [Date.now as Date?, nil] {
            let booking = Transaction(title: "Sofa", amount: 100, budget: budget, group: group)
            booking.fixedCostID = plan.id
            booking.fixedCostOccurrenceDate = date
            context.insert(booking)
        }
        try context.save()
        return plan
    }

    private func plans(in context: ModelContext) throws -> [FixedCost] {
        try context.fetch(FetchDescriptor<FixedCost>()).filter(\.isInstallment)
    }

    @Test func aBackupBringsThePlanBack() throws {
        let source = try container()
        let original = try fill(source.mainContext)
        let data = try ElyraBudgetBackupService.exportData(from: source.mainContext)

        // Older apps read `fixedCosts` only.
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect((json["fixedCosts"] as? [[String: Any]])?.map { $0["title"] as? String } == ["Miete"])
        #expect((json["installmentPlans"] as? [Any])?.count == 1)
        #expect(json["schemaVersion"] as? Int == 1)

        let target = try container()
        try ElyraBudgetBackupService.importData(data, into: target.mainContext)
        let copy = try #require(plans(in: target.mainContext).first)
        #expect(copy.id == original.id && copy.budget?.name == "Wohnen")
        #expect(copy.installmentTotal == 950 && copy.installmentPaidBeforeAmount == 200)
        #expect(copy.installmentPaidBeforeCount == 2)
        withExtendedLifetime((source, target)) {}
    }

    @Test func anOlderBackupKeepsThePlansOnThisDevice() throws {
        let container = try container()
        let context = container.mainContext
        let original = try fill(context)
        let data = try ElyraBudgetBackupService.exportData(from: context)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["installmentPlans"] = nil

        try ElyraBudgetBackupService.importData(JSONSerialization.data(withJSONObject: json), into: context)
        let kept = try plans(in: context)
        #expect(kept.map(\.id) == [original.id])
        #expect(kept.first?.group?.name == "Haushalt" && kept.first?.budget?.name == "Wohnen")

        // A backup that knows plans and has none replaces them.
        json["installmentPlans"] = [Any]()
        try ElyraBudgetBackupService.importData(JSONSerialization.data(withJSONObject: json), into: context)
        #expect(try plans(in: context).isEmpty)
        withExtendedLifetime(container) {}
    }

    @Test func copyingAnAreaIntoAnotherAccountKeepsTheBookingsOnThePlan() throws {
        let container = try container()
        let context = container.mainContext
        let plan = try fill(context)
        let old = plan.id
        let defaults = UserDefaults(suiteName: "RatenSicherung.\(UUID().uuidString)")!
        let origins = CopyOrigins(url: URL.temporaryDirectory.appending(path: "\(UUID().uuidString).json"))

        let group = try #require(context.fetch(FetchDescriptor<BudgetGroup>()).first)
        try AccountCopy.renew([group.id], for: UUID(), in: context, defaults: defaults, origins: origins)

        #expect(plan.id != old)
        let bookings = try context.fetch(FetchDescriptor<Transaction>())
        #expect(bookings.allSatisfy { $0.fixedCostID == plan.id })
        #expect(InstallmentSchedule(plan, transactions: bookings)?.paid == 400)
        try? FileManager.default.removeItem(at: origins.url)
        withExtendedLifetime(container) {}
    }
}
