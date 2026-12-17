import CryptoKit
import Foundation
import SwiftData

struct FixedCostDueItem: Identifiable {
    let fixedCost: FixedCost
    let dueDate: Date
    /// The rate, or what is left of an installment plan.
    let amount: Decimal

    init(fixedCost: FixedCost, dueDate: Date, amount: Decimal? = nil) {
        self.fixedCost = fixedCost
        self.dueDate = dueDate
        self.amount = amount ?? fixedCost.amount
    }

    var id: String {
        "\(fixedCost.id.uuidString)-\(dueDate.timeIntervalSinceReferenceDate)"
    }
}

enum FixedCostOccurrenceStatus: Equatable {
    case booked
    case due
    case scheduled
}

struct FixedCostOccurrence: Identifiable {
    let dueDate: Date
    let transaction: Transaction?
    let status: FixedCostOccurrenceStatus
    let amount: Decimal

    var id: String { dueDate.ISO8601Format() }
}

/// Builds stable UUIDs from a name. Two devices that book the same fixed
/// cost occurrence independently therefore create records with the same ID,
/// which the shared-area merge collapses into one instead of duplicating the
/// booking.
enum DeterministicID {
    static func uuid(for name: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(name.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5 style
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

enum FixedCostScheduler {
    static func processAutomaticBookings(
        fixedCosts: [FixedCost],
        savingsGoals: [SavingsGoal],
        transactions: [Transaction],
        modelContext: ModelContext,
        through date: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) throws {
        var existing = Set(
            transactions.compactMap { transactionMarker(for: $0, calendar: calendar) }
        )

        for fixedCost in fixedCosts where fixedCost.automaticBooking {
            guard BudgetGroupRelationshipValidator.isValid(budget: fixedCost.budget?.ifActive, in: fixedCost.group) else {
                continue
            }

            for payment in fixedCost.plannedPayments(
                through: date,
                transactions: try bookings(of: fixedCost, in: modelContext),
                calendar: calendar
            ) {
                let dueDate = payment.date
                let marker = marker(for: fixedCost.id, date: dueDate, calendar: calendar)
                guard !existing.contains(marker),
                      !SkippedOccurrences.contains(dueDate, in: fixedCost.skippedOccurrences, calendar: calendar)
                else { continue }

                _ = createBooking(
                    for: fixedCost,
                    dueDate: dueDate,
                    amount: payment.amount,
                    savingsGoals: savingsGoals,
                    automatic: true,
                    modelContext: modelContext,
                    calendar: calendar
                )
                existing.insert(marker)
            }
        }

        guard modelContext.hasChanges else { return }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    /// The ID of the new booking, or nil if there was nothing to book.
    @discardableResult
    static func book(
        fixedCost: FixedCost,
        dueDate: Date,
        savingsGoals: [SavingsGoal],
        modelContext: ModelContext
    ) throws -> UUID? {
        let existingTransactions = try bookings(of: fixedCost, in: modelContext)
        let dueMarker = marker(for: fixedCost.id, date: dueDate)
        guard !existingTransactions.contains(where: {
            transactionMarker(for: $0, calendar: .autoupdatingCurrent) == dueMarker
        }) else {
            return nil
        }

        // An installment plan books what is open at that date, and nothing
        // once it is paid off.
        var amount = fixedCost.amount
        if let plan = InstallmentSchedule(fixedCost, transactions: existingTransactions) {
            guard let payment = plan.upcoming.first(where: { marker(for: fixedCost.id, date: $0.date) == dueMarker })
            else { return nil }
            amount = payment.amount
        }

        let id = createBooking(
            for: fixedCost,
            dueDate: dueDate,
            amount: amount,
            savingsGoals: savingsGoals,
            automatic: false,
            modelContext: modelContext,
            calendar: .autoupdatingCurrent
        )
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        return id
    }

    /// Every booking that points to the fixed cost, unsaved ones included.
    private static func bookings(of fixedCost: FixedCost, in modelContext: ModelContext) throws -> [Transaction] {
        let fixedCostID = fixedCost.id
        return try modelContext.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.fixedCostID == fixedCostID })
        )
    }

    /// Creates the booking of one occurrence. It is never rounded up: round-up
    /// is for expenses a person enters by hand.
    private static func createBooking(
        for fixedCost: FixedCost,
        dueDate: Date,
        amount: Decimal,
        savingsGoals: [SavingsGoal],
        automatic: Bool,
        modelContext: ModelContext,
        calendar: Calendar
    ) -> UUID {
        let occurrenceKey = marker(for: fixedCost.id, date: dueDate, calendar: calendar)
        let linkedGoal = savingsGoals.first {
            !$0.isArchived && $0.type == .goal && $0.fixedCost === fixedCost
        }
        let availableAmount = linkedGoal?.savedAmount(asOf: dueDate) ?? 0
        let coveredAmount = min(max(availableAmount, 0), amount)

        var redemption: SavingsContribution?
        if let linkedGoal, coveredAmount > 0 {
            let contribution = SavingsContribution(
                amount: -coveredAmount,
                date: dueDate,
                note: String(localized: "Fixkosten bezahlt: \(fixedCost.title)"),
                automatic: true,
                occurrenceDate: dueDate,
                goal: linkedGoal
            )
            contribution.id = DeterministicID.uuid(for: "fixedcost-redemption|" + occurrenceKey)
            redemption = contribution
            modelContext.insert(contribution)
        }

        let transaction = Transaction(
            title: fixedCost.title,
            amount: amount,
            date: dueDate,
            note: fixedCost.note,
            type: .expense,
            budget: fixedCost.budget?.ifActive,
            group: fixedCost.group ?? fixedCost.budget?.group
        )
        transaction.id = DeterministicID.uuid(for: "fixedcost-booking|" + occurrenceKey)
        transaction.fixedCostID = fixedCost.id
        transaction.fixedCostOccurrenceDate = dueDate
        transaction.fixedCostBookingAutomatic = automatic
        transaction.savingsGoalCoveredAmount = coveredAmount > 0 ? coveredAmount : nil
        if let redemption {
            // Keep the fixed-cost booking and the goal redemption together so
            // deleting or syncing one cannot leave the other behind.
            transaction.savingsContributionID = redemption.id
            redemption.transactionID = transaction.id
        }
        modelContext.insert(transaction)
        return transaction.id
    }

    static func pendingManualBookings(
        fixedCosts: [FixedCost],
        transactions: [Transaction],
        through date: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [FixedCostDueItem] {
        let existing = Set(
            transactions.compactMap { transactionMarker(for: $0, calendar: calendar) }
        )

        return fixedCosts
            .filter { !$0.automaticBooking }
            .flatMap { fixedCost in
                fixedCost.plannedPayments(through: date, transactions: transactions, calendar: calendar)
                    .filter {
                        !existing.contains(
                            marker(for: fixedCost.id, date: $0.date, calendar: calendar)
                        )
                            && !SkippedOccurrences.contains($0.date, in: fixedCost.skippedOccurrences, calendar: calendar)
                    }
                    .map { FixedCostDueItem(fixedCost: fixedCost, dueDate: $0.date, amount: $0.amount) }
            }
            .sorted { $0.dueDate < $1.dueDate }
    }

    static func history(
        for fixedCost: FixedCost,
        transactions: [Transaction],
        through date: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [FixedCostOccurrence] {
        let linkedTransactions = transactions
            .filter { $0.fixedCostID == fixedCost.id && $0.fixedCostOccurrenceDate != nil }
            .sorted { ($0.fixedCostOccurrenceDate ?? .distantPast) < ($1.fixedCostOccurrenceDate ?? .distantPast) }

        var transactionByDate: [String: Transaction] = [:]
        for transaction in linkedTransactions {
            guard let occurrenceDate = transaction.fixedCostOccurrenceDate else { continue }
            let key = dayKey(for: occurrenceDate, calendar: calendar)
            transactionByDate[key] = transactionByDate[key] ?? transaction
        }
        let currentDay = calendar.startOfDay(for: date)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: currentDay) ?? currentDay
        // Past dates and the next one. An installment plan has none after its
        // last rate.
        let nextDate: Date? = if let plan = InstallmentSchedule(fixedCost, transactions: transactions, calendar: calendar) {
            plan.upcoming.first { $0.date >= tomorrow }?.date
        } else {
            fixedCost.nextDueDate(after: tomorrow, calendar: calendar)
        }
        let scheduled = fixedCost.plannedPayments(
            through: nextDate ?? currentDay,
            transactions: transactions,
            calendar: calendar
        )
        let scheduledDates = scheduled.map(\.date)
        let allKeys = Set(transactionByDate.keys).union(
            scheduledDates.map { dayKey(for: $0, calendar: calendar) }
        )

        return allKeys.compactMap { key in
            guard let occurrenceDate = (
                transactionByDate[key]?.fixedCostOccurrenceDate
                    ?? scheduledDates.first(where: { dayKey(for: $0, calendar: calendar) == key })
            ) else { return nil }

            if let transaction = transactionByDate[key] {
                return FixedCostOccurrence(
                    dueDate: occurrenceDate,
                    transaction: transaction,
                    status: .booked,
                    amount: transaction.amount
                )
            }

            return FixedCostOccurrence(
                dueDate: occurrenceDate,
                transaction: nil,
                status: occurrenceDate <= calendar.startOfDay(for: date) && !fixedCost.automaticBooking
                    ? .due
                    : .scheduled,
                amount: scheduled.first { dayKey(for: $0.date, calendar: calendar) == key }?.amount
                    ?? fixedCost.amount
            )
        }
        .sorted { $0.dueDate > $1.dueDate }
    }

    static func marker(
        for id: UUID,
        date: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        "\(id.uuidString)-\(dayKey(for: date, calendar: calendar))"
    }

    private static func transactionMarker(
        for transaction: Transaction,
        calendar: Calendar
    ) -> String? {
        guard let id = transaction.fixedCostID,
              let date = transaction.fixedCostOccurrenceDate else {
            return nil
        }
        return marker(for: id, date: date, calendar: calendar)
    }

    private static func dayKey(for date: Date, calendar: Calendar) -> String {
        let day = OccurrenceDay.components(for: date, calendar: calendar)
        return "\(day.year)-\(day.month)-\(day.day)"
    }
}
