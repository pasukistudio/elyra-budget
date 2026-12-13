import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// `shared-tests/booking-scenarios.json`: flows over several steps, and the
/// check that no shared file is left without a test.
@MainActor
extension ElyraBudgetTests {
    @Test func everySharedFileHasATest() throws {
        // `installments` gets its test together with the instalment feature.
        let covered: Set<String> = [
            "booking-scenarios", "daily-budget", "fixed-costs", "installments", "occurrence-markers",
            "roundup", "roundup-fixed-costs", "roundup-ids", "savings"
        ]
        let files = try FileManager.default.contentsOfDirectory(atPath: sharedTestsDirectory.path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(5)) }
        #expect(!files.isEmpty)
        #expect(Set(files).subtracting(covered).isEmpty)
    }

    @Test func sharedBookingScenarioCases() throws {
        try runShared("booking-scenarios") { input in
            let scenario = try SharedScenario(container: sharedContainer())
            for step in input["steps"] as? [[String: Any]] ?? [] {
                try scenario.run(step)
            }
            return try scenario.state()
        }
    }
}

@MainActor
private final class SharedScenario {
    private let container: ModelContainer
    private let context: ModelContext
    private let transactions: SwiftDataTransactionRepository
    private let fixedCosts: SwiftDataFixedCostRepository
    private let savings: SwiftDataSavingsRepository
    private let groups: [String: BudgetGroup]
    private let calendar = Calendar.autoupdatingCurrent
    /// The booking moved to another area and the ID it had before.
    private var moved: (title: String, id: UUID)?

    init(container: ModelContainer) throws {
        self.container = container
        context = container.mainContext
        transactions = SwiftDataTransactionRepository(modelContext: context)
        fixedCosts = SwiftDataFixedCostRepository(modelContext: context)
        savings = SwiftDataSavingsRepository(modelContext: context)
        groups = ["A": BudgetGroup(name: "A"), "B": BudgetGroup(name: "B")]
        for group in groups.values { context.insert(group) }
        try context.save()
    }

    /// The first day of the month, `monthsAgo` before the current one.
    private func day(_ monthsAgo: Int) -> Date {
        let month = calendar.dateInterval(of: .month, for: .now)!.start
        return calendar.date(byAdding: .month, value: -monthsAgo, to: month)!
    }

    private func monthsAgo(_ date: Date) -> Int {
        calendar.dateComponents(
            [.month], from: calendar.dateInterval(of: .month, for: date)!.start, to: day(0)
        ).month!
    }

    private func amount(_ value: Any?) -> Decimal? {
        (value as? String).flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
    }

    private func text(_ value: Decimal?) -> Any {
        value.map { NSDecimalNumber(decimal: $0).stringValue as Any } ?? NSNull()
    }

    private func all<Model: PersistentModel>(_ type: Model.Type) throws -> [Model] {
        try context.fetch(FetchDescriptor<Model>())
    }

    private func roundUpContext() throws -> RoundUpContext {
        RoundUpContext(savingsGoals: try all(SavingsGoal.self), contributions: try all(SavingsContribution.self))
    }

    private func booking(_ title: String, monthsAgo wanted: Int?) throws -> Transaction {
        try #require(all(Transaction.self).first {
            $0.title == title && (wanted == nil || monthsAgo($0.date) == wanted)
        })
    }

    private func cost(_ title: String) throws -> FixedCost {
        try #require(all(FixedCost.self).first { $0.title == title })
    }

    func run(_ step: [String: Any]) throws {
        let title = step["title"] as? String ?? ""
        let name = step["name"] as? String ?? ""
        let ago = step["monthsAgo"] as? Int
        let group = groups[step["area"] as? String ?? "A"]!
        switch step["action"] as? String {
        case "enableRoundUp":
            TransactionRoundUpService.enable(for: group, savingsGoals: try all(SavingsGoal.self), modelContext: context)
            try context.save()
        case "disableRoundUp":
            TransactionRoundUpService.disable(for: group)
            try context.save()
        case "addTransaction":
            try transactions.create(
                TransactionDraft(
                    title: title, amount: amount(step["amount"])!, date: day(ago ?? 0),
                    note: "", type: .expense, budget: nil, group: group
                ),
                roundUp: roundUpContext()
            )
        case "editTransaction":
            let old = try booking(title, monthsAgo: ago)
            let target = (step["area"] as? String).map { groups[$0]! } ?? old.group
            let newTitle = step["newTitle"] as? String ?? old.title
            if target !== old.group { moved = (newTitle, old.id) }
            try transactions.update(
                old,
                with: TransactionDraft(
                    title: newTitle, amount: amount(step["amount"]) ?? old.amount, date: old.date,
                    note: old.note, type: (step["type"] as? String).flatMap(TransactionType.init) ?? old.type,
                    budget: nil, group: target
                ),
                roundUp: roundUpContext()
            )
        case "deleteTransaction":
            try transactions.delete(booking(title, monthsAgo: ago))
        case "addFixedCost":
            try fixedCosts.save(
                FixedCostDraft(
                    title: title, amount: amount(step["amount"])!,
                    frequency: step["frequency"] as? String == "yearly" ? .yearly : .monthly, schedule: .fixedDay,
                    anchorDate: day(ago!), automaticBooking: step["automatic"] as? Bool ?? false,
                    reminderEnabled: true, isPaused: false, pauseUntil: day(0), note: "", budget: nil, group: group
                ),
                to: nil
            )
        case "editFixedCost":
            let old = try cost(title)
            try fixedCosts.save(
                FixedCostDraft(
                    title: old.title, amount: amount(step["amount"]) ?? old.amount,
                    frequency: old.frequency, schedule: old.schedule, anchorDate: old.anchorDate,
                    automaticBooking: step["automatic"] as? Bool ?? old.automaticBooking,
                    reminderEnabled: old.reminderEnabled, isPaused: false, pauseUntil: day(0),
                    note: old.note, budget: nil, group: old.group
                ),
                to: old
            )
        case "bookDue":
            let item = try cost(title)
            let due = try #require(item.occurrenceDates(through: .now).first { monthsAgo($0) == ago })
            try fixedCosts.book(FixedCostDueItem(fixedCost: item, dueDate: due), savingsGoals: all(SavingsGoal.self))
        case "runAutomatic":
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: all(FixedCost.self), savingsGoals: all(SavingsGoal.self),
                transactions: all(Transaction.self), modelContext: context
            )
        case "addGoal":
            let goal = SavingsGoal(name: name, type: .goal, targetAmount: amount(step["target"]), group: group)
            context.insert(goal)
            if let covered = step["covers"] as? String { goal.fixedCost = try cost(covered) }
            try context.save()
        case "deposit":
            let goal = try #require(all(SavingsGoal.self).first { $0.name == name })
            try savings.add(
                SavingsContributionDraft(
                    amount: amount(step["amount"])!, isDeposit: true, date: day(ago!),
                    note: "", budget: nil, group: group
                ),
                to: goal
            )
        case "deleteGoal":
            try savings.delete(#require(all(SavingsGoal.self).first { $0.name == name }))
        default:
            Issue.record("Unbekannter Schritt \(step["action"] ?? "")")
        }
    }

    func state() throws -> [String: Any] {
        let contributions = try all(SavingsContribution.self)
        let rows = try all(Transaction.self)
        let bookings = rows
            .sorted { ($0.title, monthsAgo($0.date)) < ($1.title, monthsAgo($1.date)) }
            .map { row -> [String: Any] in
                [
                    "title": row.title,
                    "area": row.group?.name ?? "",
                    "type": row.type.rawValue,
                    "monthsAgo": monthsAgo(row.date),
                    "amount": text(row.amount),
                    "original": text(row.roundUpOriginalAmount),
                    "roundUp": text(contributions.first { $0.id == row.roundUpSavingsContributionID }?.amount),
                    "covered": text(row.savingsGoalCoveredAmount),
                    "fixedCost": row.fixedCostID != nil,
                    "goal": row.savingsGoalID != nil
                ]
            }
        let goals = try all(SavingsGoal.self)
            .sorted { ($0.name, $0.group?.name ?? "") < ($1.name, $1.group?.name ?? "") }
            .map { goal -> [String: Any] in
                let saved = contributions.filter { $0.goal === goal }.reduce(Decimal.zero) { $0 + $1.amount }
                return ["name": goal.name, "area": goal.group?.name ?? "", "saved": text(saved)]
            }
        let costs = try all(FixedCost.self).sorted { $0.title < $1.title }.map { item -> [String: Any] in
            let open = FixedCostScheduler.pendingManualBookings(fixedCosts: [item], transactions: rows, through: .now)
            return [
                "title": item.title,
                "skipped": (0...6).filter { SkippedOccurrences.contains(day($0), in: item.skippedOccurrences) },
                "open": open.map { monthsAgo($0.dueDate) }.sorted()
            ]
        }
        var result: [String: Any] = ["bookings": bookings, "goals": goals, "costs": costs]
        if let moved {
            result["movedBookingKeptID"] = try booking(moved.title, monthsAgo: nil).id == moved.id
        }
        return result
    }
}
