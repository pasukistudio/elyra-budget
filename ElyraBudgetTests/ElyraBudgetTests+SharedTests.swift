import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Reads `shared-tests/*.json` (the same files Android reads) and checks the
/// iOS logic against them. With `TEST_RUNNER_SHARED_TESTS_RECORD=1` cases
/// without an `expected` get the current iOS result written into the file;
/// review the diff before committing.
@MainActor
extension ElyraBudgetTests {
    // MARK: Files

    private var sharedTestsDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "shared-tests", directoryHint: .isDirectory)
    }

    private func loadShared(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: sharedTestsDirectory.appending(path: "\(name).json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func canonical(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(["v": value]),
              let data = try? JSONSerialization.data(withJSONObject: ["v": value], options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "\(value)" }
        return text
    }

    private var recording: Bool {
        ProcessInfo.processInfo.environment["SHARED_TESTS_RECORD"] == "1"
    }

    /// Runs every case of a file and compares or records.
    private func runShared(_ name: String, evaluate: ([String: Any]) throws -> Any) throws {
        var file = try loadShared(name)
        #expect(file["version"] as? Int == 1)
        var cases = try #require(file["cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        var changed = false
        for index in cases.indices {
            let input = try #require(cases[index]["input"] as? [String: Any])
            let caseName = cases[index]["name"] as? String ?? "#\(index)"
            let actual = try evaluate(input)
            if let expected = cases[index]["expected"] {
                #expect(canonical(actual) == canonical(expected), "\(name): \(caseName)")
            } else if recording {
                cases[index]["expected"] = actual
                changed = true
            } else {
                Issue.record("\(name): \(caseName) hat keine erwartete Ausgabe")
            }
        }
        if changed {
            file["cases"] = cases
            let data = try JSONSerialization.data(
                withJSONObject: file,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            try (data + Data("\n".utf8)).write(to: sharedTestsDirectory.appending(path: "\(name).json"), options: .atomic)
        }
    }

    // MARK: Helpers

    private func sharedCalendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    /// "2026-12-01" as midnight in the calendar's zone.
    private func sharedDay(_ text: String, _ calendar: Calendar) -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
    }

    private func sharedDayText(_ date: Date, _ calendar: Calendar) -> String {
        let day = OccurrenceDay.components(for: date, calendar: calendar)
        return String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
    }

    private func sharedDecimal(_ value: Any?) -> Decimal? {
        guard let text = value as? String else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func sharedAmountText(_ value: Decimal?) -> Any {
        guard let value else { return NSNull() }
        return NSDecimalNumber(decimal: value).stringValue
    }

    private func sharedContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    // MARK: Tests

    @Test func sharedRoundUpCases() throws {
        try runShared("roundup") { input in
            let container = try sharedContainer()
            let context = container.mainContext
            let repository = SwiftDataTransactionRepository(modelContext: context)
            let group = BudgetGroup(name: "Bereich")
            group.roundUpTransactionsEnabled = input["roundUpEnabled"] as? Bool ?? false
            context.insert(group)
            var results: [[String: Any]] = []
            var current: Transaction?
            for step in input["steps"] as? [[String: Any]] ?? [] {
                let type = TransactionType(rawValue: step["type"] as? String ?? "expense") ?? .expense
                let amount = sharedDecimal(step["amount"]) ?? 0
                let draft = TransactionDraft(
                    title: "Einkauf", amount: amount, date: Date(timeIntervalSince1970: 1_790_000_000),
                    note: "", type: type, budget: nil, group: group
                )
                let roundUp = RoundUpContext(
                    savingsGoals: try context.fetch(FetchDescriptor<SavingsGoal>()),
                    contributions: try context.fetch(FetchDescriptor<SavingsContribution>())
                )
                if step["action"] as? String == "update", let existing = current {
                    try repository.update(existing, with: draft, roundUp: roundUp)
                } else {
                    try repository.create(draft, roundUp: roundUp)
                }
                let transaction = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
                current = transaction
                let contributions = try context.fetch(FetchDescriptor<SavingsContribution>())
                    .filter { $0.id == transaction.roundUpSavingsContributionID }
                results.append([
                    "amount": sharedAmountText(transaction.amount),
                    "original": sharedAmountText(transaction.roundUpOriginalAmount),
                    "contribution": sharedAmountText(contributions.first?.amount)
                ])
            }
            return results
        }
    }

    @Test func sharedRoundUpFixedCostCases() throws {
        try runShared("roundup-fixed-costs") { input in
            let container = try sharedContainer()
            let context = container.mainContext
            let transactions = SwiftDataTransactionRepository(modelContext: context)
            let fixedCosts = SwiftDataFixedCostRepository(modelContext: context)
            let group = BudgetGroup(name: "Bereich")
            context.insert(group)
            let today = Calendar.autoupdatingCurrent.startOfDay(for: .now)
            for step in input["steps"] as? [[String: Any]] ?? [] {
                let goals = try context.fetch(FetchDescriptor<SavingsGoal>())
                switch step["action"] as? String {
                case "create":
                    let draft = TransactionDraft(
                        title: "Einkauf", amount: sharedDecimal(step["amount"]) ?? 0,
                        date: today, note: "", type: .expense, budget: nil, group: group
                    )
                    try transactions.create(draft, roundUp: RoundUpContext(
                        savingsGoals: goals,
                        contributions: try context.fetch(FetchDescriptor<SavingsContribution>())
                    ))
                case "enableRoundUp":
                    TransactionRoundUpService.enable(for: group, savingsGoals: goals, modelContext: context)
                case "bookFixedCost":
                    let automatic = step["automatic"] as? Bool ?? false
                    let draft = FixedCostDraft(
                        title: "Fixkost", amount: sharedDecimal(step["amount"]) ?? 0,
                        frequency: .monthly, schedule: .fixedDay, anchorDate: today,
                        automaticBooking: automatic, reminderEnabled: false,
                        isPaused: false, pauseUntil: today, note: "", budget: nil, group: group
                    )
                    let cost = try fixedCosts.save(draft, to: nil)
                    if automatic {
                        try fixedCosts.processAutomaticBookings(
                            for: cost, savingsGoals: goals,
                            transactions: try fixedCosts.allTransactions()
                        )
                    } else {
                        let due = try #require(cost.occurrenceDates(through: .now).first)
                        try fixedCosts.book(FixedCostDueItem(fixedCost: cost, dueDate: due), savingsGoals: goals)
                    }
                case "import":
                    let draft = TransactionDraft(
                        title: "Import", amount: sharedDecimal(step["amount"]) ?? 0,
                        date: today, note: "", type: .expense, budget: nil, group: group
                    )
                    try transactions.importTransactions([draft], roundUp: RoundUpContext(
                        savingsGoals: goals,
                        contributions: try context.fetch(FetchDescriptor<SavingsContribution>())
                    ))
                case "legacyRoundedFixedCost":
                    // A fixed-cost booking rounded earlier: rounded amount,
                    // original and the reserve contribution.
                    let original = sharedDecimal(step["amount"]) ?? 0
                    var rounded = Decimal.zero
                    var source = original
                    NSDecimalRound(&rounded, &source, 0, .up)
                    let reserve = TransactionRoundUpService.reserveName
                    let goal = goals.first { $0.name == reserve } ?? SavingsGoal(name: reserve, type: .reserve, group: group)
                    if goal.modelContext == nil { context.insert(goal) }
                    group.roundUpReserveID = goal.id
                    let booking = Transaction(
                        title: "Fixkost", amount: rounded, date: today, note: "",
                        type: .expense, budget: nil, group: group
                    )
                    booking.fixedCostID = UUID()
                    booking.fixedCostOccurrenceDate = today
                    booking.roundUpOriginalAmount = original
                    let contribution = SavingsContribution(
                        amount: rounded - original, date: today, note: "Aufrundung für Fixkost",
                        automatic: true, occurrenceDate: today, goal: goal
                    )
                    contribution.transactionID = booking.id
                    booking.roundUpSavingsContributionID = contribution.id
                    context.insert(booking)
                    context.insert(contribution)
                    try context.save()
                case "startup":
                    try TransactionRoundUpService.applyAllIfNeeded(
                        transactions: try context.fetch(FetchDescriptor<Transaction>()),
                        groups: [group], savingsGoals: goals,
                        contributions: try context.fetch(FetchDescriptor<SavingsContribution>()),
                        modelContext: context
                    )
                default:
                    Issue.record("Unbekannter Schritt")
                }
            }
            let contributions = try context.fetch(FetchDescriptor<SavingsContribution>())
            return try context.fetch(FetchDescriptor<Transaction>())
                .sorted { $0.title < $1.title }
                .map { transaction -> [String: Any] in
                    let contribution = contributions.first { $0.id == transaction.roundUpSavingsContributionID }
                    return [
                        "title": transaction.title,
                        "amount": sharedAmountText(transaction.amount),
                        "original": sharedAmountText(transaction.roundUpOriginalAmount),
                        "contribution": sharedAmountText(contribution?.amount)
                    ]
                }
        }
    }

    @Test func sharedRoundUpIDCases() throws {
        try runShared("roundup-ids") { input in
            let transaction = Transaction(title: "ID", amount: 1, type: .expense)
            transaction.id = UUID(uuidString: input["transactionID"] as! String)!
            return ["contributionID": TransactionRoundUpService.contributionID(for: transaction).uuidString]
        }
    }

    @Test func sharedFixedCostCases() throws {
        try runShared("fixed-costs") { input in
            let zone = sharedCalendar(input["zone"] as? String ?? "UTC")
            let anchorZone = sharedCalendar(input["anchorZone"] as? String ?? input["zone"] as? String ?? "UTC")
            let cost = FixedCost(
                title: "Test", amount: 10,
                frequency: FixedCostFrequency(rawValue: input["frequency"] as! String)!,
                schedule: FixedCostSchedule(rawValue: input["schedule"] as! String)!,
                anchorDate: sharedDay(input["anchor"] as! String, anchorZone),
                dayOfMonth: input["dayOfMonth"] as? Int ?? 1,
                automaticBooking: false
            )
            if let effective = input["effective"] as? String {
                cost.configurationEffectiveDate = sharedDay(effective, anchorZone)
            }
            if input["paused"] as? Bool == true {
                cost.isPaused = true
                cost.pauseUntil = (input["pauseUntil"] as? String).map { sharedDay($0, zone) }
            }
            for day in input["skipped"] as? [String] ?? [] {
                cost.skippedOccurrences = SkippedOccurrences.adding(
                    sharedDay(day, zone), to: cost.skippedOccurrences, calendar: zone
                )
            }
            let through = sharedDay(input["through"] as! String, zone)
            let from = (input["from"] as? String).map { sharedDay($0, zone) }
            let dates = cost.occurrenceDates(from: from, through: through, calendar: zone)

            var result: [String: Any] = ["occurrences": dates.map { sharedDayText($0, zone) }]
            if let booked = input["booked"] as? [String] {
                let transactions = booked.map { day -> Transaction in
                    let date = sharedDay(day, zone)
                    let transaction = Transaction(title: "Test", amount: 10, date: date, type: .expense)
                    transaction.fixedCostID = cost.id
                    transaction.fixedCostOccurrenceDate = date
                    return transaction
                }
                result["pending"] = FixedCostScheduler.pendingManualBookings(
                    fixedCosts: [cost], transactions: transactions, through: through, calendar: zone
                ).map { sharedDayText($0.dueDate, zone) }
                result["nextOpen"] = cost.nextOpenDueDate(
                    transactions: transactions, calendar: zone
                ).map { sharedDayText($0, zone) } ?? NSNull()
            }
            return result
        }
    }

    @Test func sharedInstallmentCases() throws {
        try runShared("installments") { input in
            let zone = sharedCalendar(input["zone"] as? String ?? "UTC")
            let anchorZone = sharedCalendar(input["anchorZone"] as? String ?? input["zone"] as? String ?? "UTC")
            let total = sharedDecimal(input["total"])!
            let rate = sharedDecimal(input["rate"])
                ?? InstallmentSchedule.rate(total: total, count: input["count"] as! Int)
            let anchor = sharedDay(input["anchor"] as! String, anchorZone)
            let cost = FixedCost(
                title: "Test", amount: rate, anchorDate: anchor,
                dayOfMonth: input["dayOfMonth"] as! Int, automaticBooking: false
            )
            cost.installmentTotal = total
            cost.installmentPaidBeforeAmount = sharedDecimal(input["paidBeforeAmount"]) ?? 0
            cost.installmentPaidBeforeCount = input["paidBeforeCount"] as? Int ?? 0
            if input["paused"] as? Bool == true {
                cost.isPaused = true
                cost.pauseUntil = (input["pauseUntil"] as? String).map { sharedDay($0, zone) }
            }
            for day in input["skipped"] as? [String] ?? [] {
                cost.skippedOccurrences = SkippedOccurrences.adding(
                    sharedDay(day, zone), to: cost.skippedOccurrences, calendar: zone
                )
            }
            // A booking without `occurrence` is a special payment.
            let transactions = (input["bookings"] as? [[String: Any]] ?? []).map { booking -> Transaction in
                let occurrence = (booking["occurrence"] as? String).map { sharedDay($0, zone) }
                let transaction = Transaction(
                    title: "Test", amount: sharedDecimal(booking["amount"])!, date: occurrence ?? anchor,
                    type: TransactionType(rawValue: booking["type"] as? String ?? "expense")!
                )
                transaction.fixedCostID = cost.id
                transaction.fixedCostOccurrenceDate = occurrence
                return transaction
            }
            let plan = try #require(InstallmentSchedule(cost, transactions: transactions, calendar: zone))
            return [
                "rate": sharedAmountText(rate),
                "open": sharedAmountText(plan.open),
                "overpaid": sharedAmountText(plan.overpaid),
                "paidCount": plan.paidCount,
                "totalCount": plan.totalCount.map { $0 as Any } ?? NSNull(),
                "end": plan.endDate.map { sharedDayText($0, zone) as Any } ?? NSNull(),
                "upcoming": plan.upcoming.map {
                    ["date": sharedDayText($0.date, zone), "amount": sharedAmountText($0.amount)]
                }
            ]
        }
    }

    @Test func sharedSavingsCases() throws {
        try runShared("savings") { input in
            let zone = sharedCalendar(input["zone"] as? String ?? "UTC")
            let anchorZone = sharedCalendar(input["anchorZone"] as? String ?? input["zone"] as? String ?? "UTC")
            let container = try sharedContainer()
            let context = container.mainContext
            let automatic = (input["kind"] as? String == "autoBooking") || (input["automatic"] as? Bool == true)
            let goal = SavingsGoal(
                name: "Ziel",
                type: sharedDecimal(input["target"]) == nil ? .reserve : .goal,
                targetAmount: sharedDecimal(input["target"]),
                targetDate: (input["targetDate"] as? String).map { sharedDay($0, zone) },
                contributionAmount: sharedDecimal(input["contribution"]) ?? 0,
                frequency: SavingsFrequency(rawValue: input["frequency"] as? String ?? "monthly")!,
                anchorDate: sharedDay(input["anchor"] as! String, anchorZone),
                automaticBooking: automatic
            )
            goal.dayOfMonth = input["dayOfMonth"] as? Int ?? 1
            context.insert(goal)
            for day in input["skipped"] as? [String] ?? [] {
                goal.skippedOccurrences = SkippedOccurrences.adding(
                    sharedDay(day, zone), to: goal.skippedOccurrences, calendar: zone
                )
            }
            let existing = (input["saved"] as? [[String: String]] ?? [])
                + (input["contributions"] as? [[String: String]] ?? [])
            for entry in existing {
                let date = sharedDay(entry["date"]!, zone)
                let occurrence = entry["occurrence"].map { sharedDay($0, zone) }
                let contribution = SavingsContribution(
                    amount: sharedDecimal(entry["amount"])!, date: date,
                    automatic: occurrence != nil, occurrenceDate: occurrence, goal: goal
                )
                context.insert(contribution)
            }
            try context.save()

            if input["kind"] as? String == "forecast" {
                let forecast = SavingsGoalForecast.calculate(
                    for: goal, asOf: sharedDay(input["asOf"] as! String, zone), calendar: zone
                )
                return [
                    "completion": forecast.estimatedCompletionDate.map { sharedDayText($0, zone) } ?? NSNull(),
                    "onTrack": forecast.isOnTrack.map { $0 as Any } ?? NSNull(),
                    "hasExplanation": forecast.explanation != nil
                ] as [String: Any]
            }

            let today = sharedDay(input["today"] as! String, zone)
            try SavingsGoalScheduler.processAutomaticBookings(
                goals: [goal], transactions: [], modelContext: context, through: today, calendar: zone
            )
            return try context.fetch(FetchDescriptor<Transaction>())
                .compactMap { transaction -> [String: Any]? in
                    guard let date = transaction.savingsGoalOccurrenceDate else { return nil }
                    return ["date": sharedDayText(date, zone), "amount": sharedAmountText(transaction.amount)]
                }
                .sorted { ($0["date"] as! String) < ($1["date"] as! String) }
        }
    }

    @Test func sharedOccurrenceMarkerCases() throws {
        try runShared("occurrence-markers") { input in
            let created = sharedCalendar(input["createdIn"] as! String)
            let read = sharedCalendar(input["readIn"] as! String)
            let local = (input["local"] as! String)
            let parts = local.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
            let stored = created.date(from: DateComponents(
                year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4], second: parts[5]
            ))!
            let id = UUID(uuidString: input["id"] as! String)!
            let fixed = FixedCostScheduler.marker(for: id, date: stored, calendar: read)
            let savings = SavingsGoalScheduler.marker(for: id, date: stored, calendar: read)
            return [
                "fixedCostMarker": fixed,
                "savingsMarker": savings,
                "skippedKey": SkippedOccurrences.key(for: stored, calendar: read),
                "fixedCostBookingID": DeterministicID.uuid(for: "fixedcost-booking|" + fixed).uuidString,
                "savingsBookingID": DeterministicID.uuid(for: "savings-booking|" + savings).uuidString,
                "savingsContributionID": DeterministicID.uuid(for: "savings-contribution|" + savings).uuidString
            ]
        }
    }
}
