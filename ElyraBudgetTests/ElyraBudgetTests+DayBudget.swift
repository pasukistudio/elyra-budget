import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    // MARK: Gemeinsame Fälle

    @Test func sharedDailyBudgetCases() throws {
        try runShared("daily-budget") { input in
            try dailyBudget(input)
        }
    }

    private func dailyBudget(_ input: [String: Any]) throws -> Any {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: input["zone"] as? String ?? "")!
        func day(_ value: Any?) -> Date {
            let parts = (value as? String ?? "").split(separator: "-").compactMap { Int($0) }
            return calendar.date(from: DateComponents(
                year: parts[0], month: parts[1], day: parts.count > 2 ? parts[2] : 1
            ))!
        }
        func amount(_ value: Any?) -> Decimal {
            (value as? String).flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) } ?? 0
        }
        func text(_ value: Decimal?) -> Any {
            value.map { NSDecimalNumber(decimal: $0).stringValue as Any } ?? NSNull()
        }

        let container = try sharedContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Bereich")
        context.insert(group)
        var budgets: [String: Budget] = [:]
        for entry in input["budgets"] as? [[String: Any]] ?? [] {
            let budget = Budget(
                name: entry["key"] as? String ?? "",
                includesFixedCosts: entry["includesFixedCosts"] as? Bool ?? true,
                group: group
            )
            context.insert(budget)
            budgets[budget.name] = budget
        }
        var costs: [String: FixedCost] = [:]
        for entry in input["fixedCosts"] as? [[String: Any]] ?? [] {
            let cost = FixedCost(
                title: entry["key"] as? String ?? "",
                amount: amount(entry["amount"]),
                frequency: FixedCostFrequency(rawValue: entry["frequency"] as? String ?? "") ?? .monthly,
                anchorDate: day(entry["anchor"]),
                dayOfMonth: entry["dayOfMonth"] as? Int ?? 1,
                budget: (entry["budget"] as? String).flatMap { budgets[$0] },
                group: group
            )
            if entry["total"] != nil { cost.installmentTotal = amount(entry["total"]) }
            cost.isPaused = entry["paused"] as? Bool ?? false
            for skipped in entry["skipped"] as? [String] ?? [] {
                cost.skippedOccurrences = SkippedOccurrences.adding(day(skipped), to: cost.skippedOccurrences, calendar: calendar)
            }
            context.insert(cost)
            costs[cost.title] = cost
        }
        if let entry = input["savingsGoal"] as? [String: Any] {
            let goal = SavingsGoal(name: "Ziel", targetAmount: 10_000, group: group)
            goal.fixedCost = (entry["fixedCost"] as? String).flatMap { costs[$0] }
            context.insert(goal)
            context.insert(SavingsContribution(amount: amount(entry["saved"]), date: day(entry["date"]), goal: goal))
        }
        for entry in input["bookings"] as? [[String: Any]] ?? [] {
            let cost = (entry["fixedCost"] as? String).flatMap { costs[$0] }
            let transaction = Transaction(
                title: "Buchung",
                amount: amount(entry["amount"]),
                date: day(entry["day"]),
                type: TransactionType(rawValue: entry["type"] as? String ?? "") ?? .expense,
                budget: cost?.budget ?? (entry["budget"] as? String).flatMap { budgets[$0] },
                group: group
            )
            transaction.fixedCostID = cost?.id
            if cost != nil, entry["special"] as? Bool != true {
                transaction.fixedCostOccurrenceDate = day(entry["day"])
            }
            if entry["covered"] != nil { transaction.savingsGoalCoveredAmount = amount(entry["covered"]) }
            // "automatic" is booked by a savings plan, "manual" by hand.
            if let savings = entry["savings"] as? String {
                transaction.savingsGoalID = UUID()
                if savings == "automatic" { transaction.savingsGoalOccurrenceDate = day(entry["day"]) }
            }
            context.insert(transaction)
        }
        try context.save()

        let today = day(input["today"])
        let figures = DayBudget(
            month: day(input["month"]),
            now: today,
            limit: amount(input["monthlyBudget"]),
            transactions: try context.fetch(FetchDescriptor<Transaction>()),
            fixedCosts: try context.fetch(FetchDescriptor<FixedCost>()),
            savingsGoals: try context.fetch(FetchDescriptor<SavingsGoal>()),
            inArea: { _ in true },
            calendar: calendar
        )
        var days: [String: Any] = [:]
        for number in 1...figures.dayCount where figures.day(number).bookingCount > 0 {
            let value = figures.day(number)
            days["\(number)"] = [
                "spent": text(value.spent), "variable": text(value.variable), "income": text(value.income)
            ]
        }
        return [
            "limit": text(figures.limit),
            "bookedFixed": text(figures.bookedFixed),
            "openFixed": text(figures.openFixed),
            "savings": text(figures.savings),
            "allowance": text(figures.allowance),
            "perRemainingDay": text(figures.perRemainingDay(today: today)),
            "days": days
        ] as [String: Any]
    }

    // MARK: Status, Daten, Limit

    @Test func dayStatusFollowsTheThresholdsOfTheArea() {
        func status(_ variable: Decimal, _ allowance: Decimal, _ limit: Decimal = 3_000) -> MonthlyBudgetStatus {
            DayBudget.status(
                variable: variable, allowance: allowance, limit: limit,
                greenPercent: 70, orangePercent: 90
            )
        }
        #expect(status(50, 100) == .green)
        #expect(status(70, 100) == .orange)
        #expect(status(95, 100) == .warning)
        #expect(status(100, 100) == .exhausted)
        #expect(status(101, 100) == .exceeded)
        #expect(status(-5, 100) == .green)
        // Fixed costs fill the month.
        #expect(status(0, 0) == .green)
        #expect(status(1, 0) == .exceeded)
        #expect(status(1, 0, 0) == .noLimit)
    }

    @Test func newBookingsGetTheChosenDayAtTheCurrentTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3))!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 17, minute: 45))!
        let booked = DayBudget.bookingDate(on: day, now: now, calendar: calendar)
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: booked)
            == DateComponents(year: 2026, month: 11, day: 3, hour: 17, minute: 45))
    }

    @Test func dayStripShowsTheWeekFromTheFirstWeekdayOfTheDevice() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
        calendar.firstWeekday = 2
        #expect(DayText.week(of: day, calendar: calendar).map { calendar.component(.day, from: $0) }
            == [30, 1, 2, 3, 4, 5, 6])
        calendar.firstWeekday = 1
        #expect(DayText.week(of: day, calendar: calendar).map { calendar.component(.day, from: $0) }
            == [29, 30, 1, 2, 3, 4, 5])
    }

    @Test func dayFiguresOnlyCountTheShownArea() throws {
        let container = try sharedContainer()
        let context = container.mainContext
        let home = BudgetGroup(name: "Haushalt")
        let trip = BudgetGroup(name: "Reise", currencyRawValue: "GBP")
        context.insert(home)
        context.insert(trip)
        let now = Date()
        for group in [home, trip] {
            context.insert(Transaction(title: "Kauf", amount: 10, date: now, group: group))
            context.insert(FixedCost(title: "Abo", amount: 31, anchorDate: now, dayOfMonth: 1, group: group))
        }
        try context.save()

        let figures = DayBudget(
            month: now,
            limit: 1_000,
            transactions: try context.fetch(FetchDescriptor<Transaction>()),
            fixedCosts: try context.fetch(FetchDescriptor<FixedCost>()),
            savingsGoals: [],
            inArea: { AreaScope.contains($0, selected: home, currencyCode: "EUR") }
        )
        #expect(figures.variable == 10)
        #expect(figures.day(of: now).bookingCount == 1)
        #expect(figures.fixed <= 31)
    }

    @Test func monthlyLimitNeverAddsUpOverCurrencies() throws {
        let container = try sharedContainer()
        let context = container.mainContext
        let home = BudgetGroup(name: "Haushalt", standardMonthlyBudget: 1_000, currencyRawValue: "EUR")
        let trip = BudgetGroup(name: "Reise", standardMonthlyBudget: 500, currencyRawValue: "GBP")
        let empty = BudgetGroup(name: "Auto", currencyRawValue: "EUR")
        for group in [home, trip, empty] { context.insert(group) }
        let fuel = Budget(name: "Tanken", limit: 80, group: empty)
        let loose = Budget(name: "Sonstiges", limit: 20)
        context.insert(fuel)
        context.insert(loose)
        try context.save()

        func limit(_ selected: BudgetGroup?) -> Decimal {
            BudgetPlanFigures.monthlyLimit(
                selected: selected, groups: [home, trip, empty], budgets: [fuel, loose],
                currencyCode: "EUR", month: .now
            )
        }
        #expect(limit(nil) == 1_100)
        #expect(limit(home) == 1_000)
        #expect(limit(empty) == 80)
    }
}
