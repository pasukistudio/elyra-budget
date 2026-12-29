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
        // The list of the interface can be older than the store: the watch may
        // have booked since. So the store is asked as well.
        let stored = try modelContext.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.fixedCostID != nil })
        )
        var existing = Set(
            (transactions + stored).compactMap { transactionMarker(for: $0, calendar: calendar) }
        )

        for fixedCost in fixedCosts where fixedCost.automaticBooking {
            guard BudgetGroupRelationshipValidator.isValid(budget: fixedCost.budget?.ifActive, in: fixedCost.group) else {
                continue
            }

            for payment in fixedCost.plannedPayments(
                through: date,
                bookings: FixedCostBookings(try bookings(of: fixedCost, in: modelContext), calendar: calendar)
            ) {
                let dueDate = payment.date
                let marker = marker(for: fixedCost.id, date: dueDate, calendar: calendar)
                guard !existing.contains(marker) else { continue }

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
        try modelContext.saveOrRollback()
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
        try modelContext.saveOrRollback()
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
        let availableAmount = linkedGoal?.availableAmount(on: dueDate, calendar: calendar) ?? 0
        let coveredAmount = min(availableAmount, amount)

        var redemption: SavingsContribution?
        if let linkedGoal, coveredAmount > 0 {
            // Only for a booking by hand. An automatic one can run late, and
            // the plan goes on from its date; `resumeDate` covers what is before.
            if !automatic {
                linkedGoal.skipPassedOccurrences(calendar: calendar)
            }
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
        let bookings = FixedCostBookings(transactions, calendar: calendar)

        return fixedCosts
            .filter { !$0.automaticBooking }
            .flatMap { fixedCost in
                fixedCost.openPayments(through: date, bookings: bookings)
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
        let bookings = FixedCostBookings(
            transactions.filter { $0.fixedCostID == fixedCost.id },
            calendar: calendar
        )
        let linkedTransactions = bookings.transactions(of: fixedCost.id)
            .filter { $0.fixedCostOccurrenceDate != nil }
            .sorted { ($0.fixedCostOccurrenceDate ?? .distantPast) < ($1.fixedCostOccurrenceDate ?? .distantPast) }

        var transactionByDate: [String: Transaction] = [:]
        for transaction in linkedTransactions {
            guard let occurrenceDate = transaction.fixedCostOccurrenceDate else { continue }
            let key = OccurrenceDay.dayKey(for: occurrenceDate, calendar: calendar)
            transactionByDate[key] = transactionByDate[key] ?? transaction
        }
        let currentDay = calendar.startOfDay(for: date)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: currentDay) ?? currentDay
        // Past dates and the next one. An installment plan has none after its
        // last rate.
        let nextDate: Date? = if let plan = InstallmentSchedule(fixedCost, bookings: bookings) {
            plan.upcoming.first { $0.date >= tomorrow }?.date
        } else {
            fixedCost.nextDueDate(after: tomorrow, calendar: calendar)
        }
        let scheduled = fixedCost.plannedPayments(
            through: nextDate ?? currentDay,
            bookings: bookings
        )
        let scheduledDates = scheduled.map(\.date)
        let allKeys = Set(transactionByDate.keys).union(
            scheduledDates.map { OccurrenceDay.dayKey(for: $0, calendar: calendar) }
        )

        return allKeys.compactMap { key in
            guard let occurrenceDate = (
                transactionByDate[key]?.fixedCostOccurrenceDate
                    ?? scheduledDates.first(where: { OccurrenceDay.dayKey(for: $0, calendar: calendar) == key })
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
                amount: scheduled.first { OccurrenceDay.dayKey(for: $0.date, calendar: calendar) == key }?.amount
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
        OccurrenceDay.marker(id: id, date: date, calendar: calendar)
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
}
