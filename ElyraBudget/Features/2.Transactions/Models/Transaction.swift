//
//  Transaction.swift
//  ElyraBudget
//
//  Created by Pascal Smigielski on 06.08.26.
//

import Foundation
import SwiftData

@Model
final class Transaction {
    // MARK: - Grunddaten

    var id: UUID = UUID()

    var title: String = ""
    var amount: Decimal = 0
    var date: Date = Date()
    var note: String = ""
    var receiptFilename: String?
    /// Stable receipt reference (from the iCloud era), retained while the local
    /// asset is temporarily unavailable.
    var receiptRecordName: String?
    @Attribute(.externalStorage) var receiptData: Data?

    // MARK: - Typ

    var typeRawValue: String =
        TransactionType.expense.rawValue

    // MARK: - Budget-Zuordnung

    var budget: Budget?
    /// Optional group context for transactions without a budget assignment.
    var group: BudgetGroup?

    // MARK: - Fixkosten-Zuordnung

    /// Identifies transactions generated from a fixed cost.
    var fixedCostID: UUID?
    var fixedCostOccurrenceDate: Date?
    /// Indicates whether a fixed-cost transaction was created by the scheduler
    /// or confirmed manually by the user.
    var fixedCostBookingAutomatic: Bool?
    /// Amount of this fixed-cost booking covered by a linked savings goal.
    var savingsGoalCoveredAmount: Decimal?

    // MARK: - Sparziel-Zuordnung

    /// Identifies transactions generated from an automatic savings contribution.
    var savingsGoalID: UUID?
    var savingsContributionID: UUID?
    var savingsGoalOccurrenceDate: Date?

    /// The amount entered before automatic round-up was applied.
    var roundUpOriginalAmount: Decimal?
    /// Links the round-up difference to its automatic savings contribution.
    var roundUpSavingsContributionID: UUID?

    // MARK: - Zeitstempel

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    // MARK: - Initialisierung

    init(
        title: String = "",
        amount: Decimal = 0,
        date: Date = Date(),
        note: String = "",
        type: TransactionType = .expense,
        budget: Budget? = nil,
        group: BudgetGroup? = nil
    ) {
        self.id = UUID()
        self.title = title
        self.amount = amount
        self.date = date
        self.note = note
        self.receiptFilename = nil
        self.receiptRecordName = nil
        self.receiptData = nil
        self.typeRawValue = type.rawValue
        self.budget = budget
        self.group = group
        self.fixedCostID = nil
        self.fixedCostOccurrenceDate = nil
        self.fixedCostBookingAutomatic = nil
        self.savingsGoalCoveredAmount = nil
        self.savingsGoalID = nil
        self.savingsContributionID = nil
        self.savingsGoalOccurrenceDate = nil
        self.roundUpOriginalAmount = nil
        self.roundUpSavingsContributionID = nil
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    // MARK: - Berechnete Werte

    var type: TransactionType {
        get {
            TransactionType(
                rawValue: typeRawValue
            ) ?? .expense
        }
        set {
            typeRawValue = newValue.rawValue
        }
    }

    var signedAmount: Decimal {
        switch type {
        case .expense:
            return -absoluteAmount

        case .income,
             .refund:
            return absoluteAmount
        }
    }

    var budgetImpact: Decimal {
        switch type {
        case .expense:
            return max(absoluteAmount - (savingsGoalCoveredAmount ?? 0), 0)

        case .refund:
            return -absoluteAmount

        case .income:
            return 0
        }
    }

    /// What the booking takes from its budget: the budget's own rule when it
    /// has one, else the plain impact.
    var effectiveBudgetImpact: Decimal {
        budget?.budgetImpact(for: self) ?? budgetImpact
    }

    /// Resolves the transaction's budget context for filtering and aggregation.
    /// Older records may not have an explicit group but still belong to the
    /// group of their assigned budget.
    var effectiveGroup: BudgetGroup? {
        group ?? budget?.group
    }

    /// `date` for everything that asks for the day or the month, see
    /// `OccurrenceDay.bookingDate`.
    func localDate(in calendar: Calendar = .autoupdatingCurrent) -> Date {
        OccurrenceDay.bookingDate(
            date,
            occurrence: fixedCostOccurrenceDate ?? savingsGoalOccurrenceDate,
            calendar: calendar
        )
    }

    func isInMonth(of month: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        localDate(in: calendar).isInSameMonth(as: month, calendar: calendar)
    }

    private var absoluteAmount: Decimal {
        amount < 0
            ? -amount
            : amount
    }
}
