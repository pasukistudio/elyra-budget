import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Deleting a booking in the editor and taking it back.
@MainActor
struct LoeschenRueckgaengigTests {
    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.autoupdatingCurrent.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func all<Model: PersistentModel>(_ type: Model.Type, _ context: ModelContext) throws -> [Model] {
        try context.fetch(FetchDescriptor<Model>())
    }

    private func draft(_ title: String, amount: Decimal, group: BudgetGroup, budget: Budget? = nil) -> TransactionDraft {
        TransactionDraft(
            title: title, amount: amount, date: day(2026, 1, 5), note: "Notiz",
            type: .expense, budget: budget, group: group
        )
    }

    @Test func restoreBringsBackFieldsAndReceipt() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let budget = Budget(name: "Essen", limit: 400, group: group)
        context.insert(budget)
        let photo = try TransactionReceiptService.importPhoto(Data([0xFF, 0xD8, 1, 2, 3]))
        var draft = draft("Einkauf", amount: 12, group: group, budget: budget)
        draft.receiptFilename = photo.filename
        draft.receiptData = photo.data
        try repository.create(draft, roundUp: RoundUpContext(savingsGoals: [], contributions: []))
        let booked = try #require(try all(Transaction.self, context).first)
        let createdAt = booked.createdAt
        let url = try #require(TransactionReceiptService.url(for: photo.filename))

        let deleted = try repository.delete(booked)
        #expect(try all(Transaction.self, context).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))

        try repository.restore(deleted)
        // Twice changes nothing.
        try repository.restore(deleted)

        let back = try all(Transaction.self, context)
        #expect(back.count == 1)
        let restored = try #require(back.first)
        #expect(restored.title == "Einkauf" && restored.amount == 12 && restored.note == "Notiz")
        #expect(restored.date == day(2026, 1, 5) && restored.createdAt == createdAt)
        #expect(restored.budget === budget && restored.group === group)
        #expect(restored.receiptData == photo.data)
        #expect(restored.receiptRecordName == "receipt-\(restored.id.uuidString)")
        #expect(FileManager.default.fileExists(atPath: url.path))
        TransactionReceiptService.removeFile(named: photo.filename)
        withExtendedLifetime(container) {}
    }

    @Test func restoreBringsBackTheRoundUpContribution() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        TransactionRoundUpService.enable(for: group, savingsGoals: [], modelContext: context)
        try context.save()
        let goals = try all(SavingsGoal.self, context)
        try repository.create(
            draft("Brot", amount: Decimal(string: "4.30")!, group: group),
            roundUp: RoundUpContext(savingsGoals: goals, contributions: [])
        )
        let booked = try #require(try all(Transaction.self, context).first)

        let deleted = try repository.delete(booked)
        #expect(try all(SavingsContribution.self, context).isEmpty)
        try repository.restore(deleted)

        let restored = try #require(try all(Transaction.self, context).first)
        let contribution = try #require(try all(SavingsContribution.self, context).first)
        #expect(restored.amount == 5 && restored.roundUpOriginalAmount == Decimal(string: "4.30"))
        #expect(restored.roundUpSavingsContributionID == contribution.id)
        #expect(contribution.id == TransactionRoundUpService.contributionID(for: restored))
        #expect(contribution.transactionID == restored.id)
        #expect(contribution.amount == Decimal(string: "0.70") && contribution.goal?.id == goals.first?.id)

        // The repair at the next start changes nothing.
        try TransactionRoundUpService.applyAllIfNeeded(
            transactions: [restored], groups: [group], savingsGoals: goals,
            contributions: [contribution], modelContext: context
        )
        #expect(try all(SavingsContribution.self, context).count == 1)
        withExtendedLifetime(container) {}
    }

    @Test func automaticBookingsAreNotOfferedForUndo() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let cost = FixedCost(title: "Miete", amount: 850, anchorDate: day(2026, 1, 1), dayOfMonth: 1)
        context.insert(cost)
        let goal = SavingsGoal(
            name: "Urlaub", targetAmount: 100, contributionAmount: 10,
            anchorDate: day(2026, 1, 1), automaticBooking: true
        )
        context.insert(goal)
        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [cost], savingsGoals: [], transactions: [], modelContext: context,
            through: day(2026, 1, 2)
        )
        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal], transactions: [], modelContext: context, through: day(2026, 1, 2)
        )
        let booked = try all(Transaction.self, context)
        #expect(Set(booked.map(\.title)) == ["Miete", "Urlaub"])
        let undo = BookingUndo(staysOpen: { true })

        for booking in booked {
            let deleted = try repository.delete(booking)
            #expect(!deleted.canBeUndone)
            undo.offer(deleted)
            #expect(undo.offer == nil)
            try repository.restore(deleted)
        }

        #expect(try all(Transaction.self, context).isEmpty)
        withExtendedLifetime(container) {}
    }

    @Test func restoreTakesTheSkipOfAHandBookingBack() throws {
        let container = try container()
        let context = container.mainContext
        let fixedCosts = SwiftDataFixedCostRepository(modelContext: context)
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let cost = FixedCost(
            title: "Strom", amount: 60, anchorDate: day(2026, 1, 1), dayOfMonth: 1,
            automaticBooking: false
        )
        context.insert(cost)
        try context.save()
        _ = try fixedCosts.book(FixedCostDueItem(fixedCost: cost, dueDate: day(2026, 1, 1)), savingsGoals: [])
        // Deleting then skips the date, or the scheduler would book it again.
        cost.automaticBooking = true

        let deleted = try repository.delete(try #require(try all(Transaction.self, context).first))
        #expect(!cost.skippedOccurrences.isEmpty)
        try repository.restore(deleted)

        #expect(cost.skippedOccurrences.isEmpty)
        #expect(try all(Transaction.self, context).count == 1)
        withExtendedLifetime(container) {}
    }

    @Test func restoreKeepsTheIDOfAHandBookedCostAndItsGoalMoney() throws {
        let container = try container()
        let context = container.mainContext
        let fixedCosts = SwiftDataFixedCostRepository(modelContext: context)
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let cost = FixedCost(
            title: "Versicherung", amount: 120, anchorDate: day(2026, 1, 1), dayOfMonth: 1,
            automaticBooking: false
        )
        context.insert(cost)
        let goal = SavingsGoal(name: "Versicherung", targetAmount: 120, fixedCost: cost)
        context.insert(goal)
        context.insert(SavingsContribution(amount: 70, date: day(2025, 12, 1), goal: goal))
        try context.save()
        let item = FixedCostDueItem(fixedCost: cost, dueDate: day(2026, 1, 1))
        let id = try #require(try fixedCosts.book(item, savingsGoals: [goal]))
        let booked = try #require(try all(Transaction.self, context).first)
        let redemption = try #require(booked.savingsContributionID)

        let deleted = try repository.delete(booked)
        #expect(goal.savedAmount(asOf: day(2026, 2, 1)) == 70)
        try repository.restore(deleted)

        let restored = try #require(try all(Transaction.self, context).first)
        #expect(restored.id == id && restored.savingsContributionID == redemption)
        #expect(restored.savingsGoalCoveredAmount == 70)
        #expect(goal.savedAmount(asOf: day(2026, 2, 1)) == 0)
        withExtendedLifetime(container) {}
    }

    @Test func restoreDoesNotDoubleAnOccurrenceBookedAgain() throws {
        let container = try container()
        let context = container.mainContext
        let fixedCosts = SwiftDataFixedCostRepository(modelContext: context)
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let cost = FixedCost(
            title: "Strom", amount: 60, anchorDate: day(2026, 1, 1), dayOfMonth: 1,
            automaticBooking: false
        )
        context.insert(cost)
        try context.save()
        let item = FixedCostDueItem(fixedCost: cost, dueDate: day(2026, 1, 1))
        _ = try fixedCosts.book(item, savingsGoals: [])
        let deleted = try repository.delete(try #require(try all(Transaction.self, context).first))
        _ = try fixedCosts.book(item, savingsGoals: [])

        try repository.restore(deleted)

        #expect(try all(Transaction.self, context).count == 1)
        withExtendedLifetime(container) {}
    }

    @Test func restoreClosesAPaidOffPlanAgain() throws {
        let container = try container()
        let context = container.mainContext
        let fixedCosts = SwiftDataFixedCostRepository(modelContext: context)
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let cost = FixedCost(
            title: "Sofa", amount: 100, anchorDate: day(2026, 1, 1), dayOfMonth: 1,
            automaticBooking: false
        )
        cost.installmentTotal = 100
        context.insert(cost)
        try context.save()
        _ = try fixedCosts.book(FixedCostDueItem(fixedCost: cost, dueDate: day(2026, 1, 1)), savingsGoals: [])
        let effective = cost.configurationEffectiveDate

        cost.automaticBooking = true
        let deleted = try repository.delete(try #require(try all(Transaction.self, context).first))
        #expect(cost.configurationEffectiveDate != effective)
        try repository.restore(deleted)

        #expect(cost.configurationEffectiveDate == effective)
        #expect(InstallmentSchedule(cost, transactions: try all(Transaction.self, context))?.isPaidOff == true)
        withExtendedLifetime(container) {}
    }

    // MARK: - Abgleich

    private func synced() async throws -> (FakeSyncServer, FakeDevice, FakeDevice, Transaction) {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()
        let second = try FakeDevice(server: server)
        try await second.sync()
        let booking = try #require(try first.all(Transaction.self).first { $0.title == "Einkauf" })
        return (server, first, second, booking)
    }

    private func titles(_ device: FakeDevice) throws -> [String] {
        try device.all(Transaction.self).map(\.title).filter { $0 == "Einkauf" }
    }

    @Test func restoreAfterTheDeletionWasSyncedStays() async throws {
        let (_, first, second, booking) = try await synced()
        let repository = SwiftDataTransactionRepository(modelContext: first.context)

        let deleted = try repository.delete(booking)
        try await first.sync()
        try repository.restore(deleted)
        for _ in 0..<2 {
            try await first.sync()
            try await second.sync()
        }

        #expect(try titles(first) == ["Einkauf"])
        #expect(try titles(second) == ["Einkauf"])
    }

    @Test func restoreBeforeTheNextSyncLeavesOneBooking() async throws {
        let (_, first, second, booking) = try await synced()
        let repository = SwiftDataTransactionRepository(modelContext: first.context)

        try repository.restore(try repository.delete(booking))
        try await first.sync()
        try await second.sync()

        #expect(try titles(first) == ["Einkauf"])
        #expect(try titles(second) == ["Einkauf"])
    }

    // MARK: - Angebot

    @Test func offerForADeletionNamesTheBooking() throws {
        let undo = BookingUndo(staysOpen: { true })
        let deleted = DeletedTransaction(Transaction(title: "Kaffee", amount: 3))
        undo.offer(deleted)
        #expect(undo.offer?.deleted == deleted)
        #expect(undo.offer?.transactionIDs.isEmpty == true)
        #expect(undo.offer?.message.contains("Kaffee") == true)
    }
}
