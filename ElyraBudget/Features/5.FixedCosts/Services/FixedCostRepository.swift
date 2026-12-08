import Foundation
import SwiftData

/// The values a user can edit on a fixed cost.
struct FixedCostDraft {
    var title: String
    var amount: Decimal
    var frequency: FixedCostFrequency
    var schedule: FixedCostSchedule
    var anchorDate: Date
    var automaticBooking: Bool
    var reminderEnabled: Bool
    var isPaused: Bool
    var pauseUntil: Date
    var note: String
    var budget: Budget?
    var group: BudgetGroup?
    /// Set for an installment plan; `amount` is then the rate.
    var installment: Installment? = nil

    struct Installment {
        var total: Decimal
        var paidBeforeAmount: Decimal
        var paidBeforeCount: Int
    }
}

enum FixedCostRepositoryError: LocalizedError {
    case specialPaymentTooHigh

    var errorDescription: String? {
        "Die Sonderzahlung muss über null liegen und darf nicht höher sein als der offene Betrag."
    }
}

/// All writes to fixed costs. Views depend on this instead of `ModelContext`
/// so the storage behind it can be replaced later.
@MainActor
protocol FixedCostRepository {
    /// Creates a fixed cost, or updates `existing`.
    @discardableResult
    func save(_ draft: FixedCostDraft, to existing: FixedCost?) throws -> FixedCost
    func insert(_ fixedCost: FixedCost) throws
    func delete(_ fixedCost: FixedCost) throws
    func book(_ item: FixedCostDueItem, savingsGoals: [SavingsGoal]) throws
    /// An extra payment on an installment plan, at most what is open.
    func addSpecialPayment(_ amount: Decimal, on date: Date, to fixedCost: FixedCost) throws
    func processAutomaticBookings(
        for fixedCost: FixedCost,
        savingsGoals: [SavingsGoal],
        transactions: [Transaction]
    ) throws
    func allFixedCosts() throws -> [FixedCost]
    func allTransactions() throws -> [Transaction]
}

@MainActor
struct SwiftDataFixedCostRepository: FixedCostRepository {
    let modelContext: ModelContext
    var calendar: Calendar = .autoupdatingCurrent

    @discardableResult
    func save(_ draft: FixedCostDraft, to existing: FixedCost?) throws -> FixedCost {
        let value = existing ?? FixedCost()
        let amount = abs(draft.amount)
        // Days are compared as days: an anchor set in another zone is the same
        // day while it keeps its day (see `OccurrenceDay`), so saving after a
        // trip changes nothing and keeps the stored instant.
        let draftAnchor = OccurrenceDay.start(of: draft.anchorDate, calendar: calendar)
        let anchorDate = existing.map { sameDay($0.anchorDate, draftAnchor) ? $0.anchorDate : draftAnchor }
            ?? draftAnchor
        let draftPause = draft.isPaused ? OccurrenceDay.start(of: draft.pauseUntil, calendar: calendar) : nil
        let pauseUntil: Date? = {
            guard let draftPause else { return nil }
            if let current = existing?.pauseUntil, sameDay(current, draftPause) { return current }
            return draftPause
        }()
        let dayOfMonth = min(max(OccurrenceDay.components(for: draft.anchorDate, calendar: calendar).day, 1), 31)
        let configurationChanged = existing.map {
            $0.amount != amount
                || $0.frequency != draft.frequency
                || $0.schedule != draft.schedule
                || $0.anchorDate != anchorDate
                || $0.dayOfMonth != dayOfMonth
                || $0.automaticBooking != draft.automaticBooking
                || $0.reminderEnabled != draft.reminderEnabled
                || $0.isPaused != draft.isPaused
                || $0.pauseUntil != pauseUntil
                || $0.budget !== draft.budget
                || $0.group !== draft.group
        } ?? false
        let ruleChanged = existing.map {
            $0.frequency != draft.frequency
                || $0.schedule != draft.schedule
                || $0.anchorDate != anchorDate
                || $0.dayOfMonth != dayOfMonth
        } ?? false
        // Switching to automatic booking must not book old open dates in one go.
        let switchedToAutomatic = existing.map { !$0.automaticBooking && draft.automaticBooking } ?? false
        // Open due dates from before today, computed with the old settings.
        // They must stay open when only amount, booking or assignment change.
        let today = calendar.startOfDay(for: .now)
        let firstOpenPastDate: Date? = existing.flatMap { existing -> Date? in
            guard !ruleChanged, !switchedToAutomatic else { return nil }
            let fixedCostID = existing.id
            let linked = (try? modelContext.fetch(
                FetchDescriptor<Transaction>(predicate: #Predicate { $0.fixedCostID == fixedCostID })
            )) ?? []
            guard let open = existing.nextOpenDueDate(transactions: linked, calendar: calendar),
                  open < today else { return nil }
            return open
        }

        // A fixed cost does not become a plan or the other way round: the two
        // are stored apart on the server.
        if let installment = draft.installment, existing?.isInstallment ?? true {
            value.installmentTotal = abs(installment.total)
            value.installmentPaidBeforeAmount = abs(installment.paidBeforeAmount)
            value.installmentPaidBeforeCount = max(installment.paidBeforeCount, 0)
        }
        value.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.amount = amount
        value.frequency = draft.frequency
        value.schedule = draft.schedule
        value.anchorDate = anchorDate
        value.dayOfMonth = dayOfMonth
        if existing == nil {
            value.configurationEffectiveDate = anchorDate
        } else if configurationChanged {
            // Changes only apply from today on; past occurrences stay as booked.
            // Occurrences that are still open stay due, so editing does not
            // make them disappear.
            value.configurationEffectiveDate = max(firstOpenPastDate ?? today, anchorDate)
        }
        value.automaticBooking = draft.automaticBooking
        value.reminderEnabled = draft.reminderEnabled
        value.isPaused = draft.isPaused
        value.pauseUntil = pauseUntil
        value.note = draft.note
        value.budget = draft.budget
        value.group = draft.group
        value.updatedAt = .now
        if existing == nil { modelContext.insert(value) }
        try saveOrRollback()
        return value
    }

    private func sameDay(_ a: Date, _ b: Date) -> Bool {
        let x = OccurrenceDay.components(for: a, calendar: calendar)
        let y = OccurrenceDay.components(for: b, calendar: calendar)
        return x.year == y.year && x.month == y.month && x.day == y.day
    }

    func insert(_ fixedCost: FixedCost) throws {
        modelContext.insert(fixedCost)
        try saveOrRollback()
    }

    func delete(_ fixedCost: FixedCost) throws {
        modelContext.delete(fixedCost)
        try saveOrRollback()
    }

    func addSpecialPayment(_ amount: Decimal, on date: Date, to fixedCost: FixedCost) throws {
        let id = fixedCost.id
        let bookings = try modelContext.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.fixedCostID == id })
        )
        guard let plan = InstallmentSchedule(fixedCost, transactions: bookings, calendar: calendar),
              amount > 0, amount <= plan.open else {
            throw FixedCostRepositoryError.specialPaymentTooHigh
        }
        let payment = Transaction(
            title: "\(fixedCost.title) (Sonderzahlung)",
            amount: amount,
            date: date,
            type: .expense,
            budget: fixedCost.budget,
            group: fixedCost.group ?? fixedCost.budget?.group
        )
        // No occurrence date: it takes no rate's place.
        payment.fixedCostID = fixedCost.id
        payment.fixedCostBookingAutomatic = false
        modelContext.insert(payment)
        try saveOrRollback()
    }

    func book(_ item: FixedCostDueItem, savingsGoals: [SavingsGoal]) throws {
        do {
            try FixedCostScheduler.book(
                fixedCost: item.fixedCost,
                dueDate: item.dueDate,
                savingsGoals: savingsGoals,
                modelContext: modelContext
            )
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    func processAutomaticBookings(
        for fixedCost: FixedCost,
        savingsGoals: [SavingsGoal],
        transactions: [Transaction]
    ) throws {
        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [fixedCost],
            savingsGoals: savingsGoals,
            transactions: transactions,
            modelContext: modelContext
        )
    }

    func allFixedCosts() throws -> [FixedCost] {
        try modelContext.fetch(
            FetchDescriptor<FixedCost>(sortBy: [SortDescriptor(\.createdAt)])
        )
    }

    func allTransactions() throws -> [Transaction] {
        try modelContext.fetch(
            FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date)])
        )
    }

    private func saveOrRollback() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}
