//
//  ElyraBudgetTests.swift
//  ElyraBudgetTests
//
//  Created by Pascal Smigielski on 04.08.26.
//

import Foundation
import CloudKit
import CoreData
import SwiftData
import struct SwiftUI.Color
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func spendingSlicesCombineTheSmallestSoNothingIsMissing() {
        let spendings = [50, 40, 30, 20, 10].map {
            OverviewBudgetSpending(name: "\($0)", amount: Decimal($0), color: .blue)
        }

        let slices = OverviewBudgetSpending.limited(spendings, to: 4)

        #expect(slices.map(\.name) == ["50", "40", "30", "Weitere"])
        #expect(slices.last?.amount == 30)
        #expect(OverviewBudgetSpending.limited(Array(spendings.prefix(4)), to: 4).count == 4)
    }

    @Test func budgetGroupUsesMonthlyOverrideBeforeStandardAllowance() {
        let calendar = Calendar.current
        let august = calendar.date(from: DateComponents(year: 2026, month: 8, day: 10))!
        let september = calendar.date(from: DateComponents(year: 2026, month: 9, day: 10))!
        let group = BudgetGroup(name: "Persönlich", standardMonthlyBudget: 2_000)
        let override = BudgetGroupMonthlyAllocation(monthStart: august, amount: 2_500, group: group)
        group.monthlyAllocations = [override]

        #expect(group.monthlyBudget(for: august, calendar: calendar) == 2_500)
        #expect(group.monthlyBudget(for: september, calendar: calendar) == 2_000)
    }

    @Test func financialItemsCanShareBudgetGroup() {
        let group = BudgetGroup(name: "Gemeinschaftsbudget")
        let budget = Budget(name: "Versicherung", group: group)
        let fixedCost = FixedCost(title: "Hausratversicherung", budget: budget, group: group)
        let savingsGoal = SavingsGoal(name: "Renovierung", budget: budget, group: group)
        let transaction = Transaction(
            title: "Hausratversicherung",
            amount: 25,
            budget: budget,
            group: group
        )

        #expect(budget.group === group)
        #expect(fixedCost.group === group)
        #expect(savingsGoal.group === group)
        #expect(transaction.group === group)
    }

    @Test func transactionResolvesGroupFromAssignedBudget() {
        let group = BudgetGroup(name: "Gemeinsam")
        let budget = Budget(name: "Versicherung", group: group)
        let transaction = Transaction(title: "Hausrat", budget: budget)

        #expect(transaction.group == nil)
        #expect(transaction.effectiveGroup === group)
    }

    @Test func transactionExportsCreateShareableFiles() throws {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: 2))!
        let transaction = Transaction(
            title: "Testbuchung",
            amount: 12.50,
            date: date
        )

        for format in [TransactionExportFormat.csv, .pdf] {
            let url = try TransactionExportService.write(
                transactions: [transaction],
                month: date,
                currencyCode: "EUR",
                format: format
            )
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory))
            #expect(!isDirectory.boolValue)
            #expect(try Data(contentsOf: url).isEmpty == false)
            try FileManager.default.removeItem(at: url)
        }
    }

    @Test @MainActor func backupRoundTripPreservesDataAndRelationships() throws {
        let container = try ModelContainer(
            for: UserSettings.self,
            BudgetGroup.self,
            BudgetGroupMonthlyAllocation.self,
            Budget.self,
            Transaction.self,
            FixedCost.self,
            SavingsGoal.self,
            SavingsContribution.self,
            SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let group = BudgetGroup(name: "Persönlich", standardMonthlyBudget: 2_000)
        let budget = Budget(name: "Shoppen", limit: 200, group: group)
        let fixedCost = FixedCost(title: "Miete", amount: 800, budget: budget, group: group)
        let goal = SavingsGoal(name: "Urlaub", targetAmount: 1_000, budget: budget, group: group)
        let contribution = SavingsContribution(amount: 100, goal: goal)
        let contributionUpdatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        contribution.updatedAt = contributionUpdatedAt
        let transaction = Transaction(
            title: "Test",
            amount: 14.51,
            note: "Backup",
            budget: budget,
            group: group
        )
        transaction.receiptRecordName = "receipt-\(transaction.id.uuidString)"
        transaction.receiptData = Data("receipt".utf8)

        context.insert(group)
        context.insert(budget)
        context.insert(fixedCost)
        context.insert(goal)
        context.insert(contribution)
        context.insert(transaction)
        context.insert(
            SharedBudgetAreaTombstoneRecord(
                groupID: group.id,
                key: UUID().uuidString,
                kind: .transaction,
                deletedAt: .now
            )
        )
        try context.save()

        let data = try ElyraBudgetBackupService.exportData(from: context)
        try ElyraBudgetBackupService.importData(data, into: context)

        let importedGroups = try context.fetch(FetchDescriptor<BudgetGroup>())
        let importedBudgets = try context.fetch(FetchDescriptor<Budget>())
        let importedTransactions = try context.fetch(FetchDescriptor<Transaction>())
        let importedGoals = try context.fetch(FetchDescriptor<SavingsGoal>())
        let importedContributions = try context.fetch(FetchDescriptor<SavingsContribution>())
        let importedTombstones = try context.fetch(FetchDescriptor<SharedBudgetAreaTombstoneRecord>())

        #expect(importedGroups.count == 1)
        #expect(importedBudgets.count == 1)
        #expect(importedTransactions.count == 1)
        #expect(importedGoals.count == 1)
        #expect(importedTombstones.isEmpty)
        #expect(importedBudgets.first?.group?.id == importedGroups.first?.id)
        #expect(importedTransactions.first?.budget?.id == importedBudgets.first?.id)
        #expect(importedTransactions.first?.receiptRecordName == "receipt-\(transaction.id.uuidString)")
        #expect(importedTransactions.first?.receiptData == Data("receipt".utf8))
        #expect(importedContributions.first?.updatedAt == contributionUpdatedAt)
    }

    @Test func budgetGroupRelationshipsRejectCrossGroupAssignments() {
        let personal = BudgetGroup(name: "Persönlich")
        let shared = BudgetGroup(name: "Gemeinsam")
        let budget = Budget(name: "Versicherung", group: shared)
        let fixedCost = FixedCost(title: "Hausrat", group: shared)

        #expect(!BudgetGroupRelationshipValidator.isValid(budget: budget, in: personal))
        #expect(!BudgetGroupRelationshipValidator.isValid(fixedCost: fixedCost, in: personal))
        #expect(BudgetGroupRelationshipValidator.isValid(budget: budget, in: nil))
        #expect(BudgetGroupRelationshipValidator.isValid(fixedCost: nil, in: personal))
    }

    @Test func budgetGroupMigrationAssignsOrphanedDataEvenWhenAGroupExists() throws {
        let container = try ModelContainer(
            for: UserSettings.self,
            BudgetGroup.self,
            BudgetGroupMonthlyAllocation.self,
            Budget.self,
            Transaction.self,
            FixedCost.self,
            SavingsGoal.self,
            SavingsContribution.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let existingGroup = BudgetGroup(name: "Persönlich")
        let orphanedBudget = Budget(name: "Versicherung")
        let orphanedFixedCost = FixedCost(title: "Hausrat", budget: orphanedBudget)
        let orphanedGoal = SavingsGoal(name: "Urlaub", budget: orphanedBudget)
        let orphanedTransaction = Transaction(
            title: "Hausrat",
            amount: 25,
            type: .expense,
            budget: orphanedBudget
        )

        context.insert(existingGroup)
        context.insert(orphanedBudget)
        context.insert(orphanedFixedCost)
        context.insert(orphanedGoal)
        context.insert(orphanedTransaction)
        try context.save()

        let migratedGroup = try BudgetGroupMigration.ensureDefaultGroupAndMigrate(in: context)

        #expect(migratedGroup.persistentModelID == existingGroup.persistentModelID)
        #expect(orphanedBudget.group?.persistentModelID == existingGroup.persistentModelID)
        #expect(orphanedFixedCost.group?.persistentModelID == existingGroup.persistentModelID)
        #expect(orphanedGoal.group?.persistentModelID == existingGroup.persistentModelID)
        #expect(orphanedTransaction.group?.persistentModelID == existingGroup.persistentModelID)

        let secondRunGroup = try BudgetGroupMigration.ensureDefaultGroupAndMigrate(in: context)
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>())
        #expect(secondRunGroup.persistentModelID == existingGroup.persistentModelID)
        #expect(groups.count == 1)
    }

    @Test func expenseImpactsBudgetAsPositiveAmount() {
        let transaction = Transaction(
            amount: 42.50,
            type: .expense
        )

        #expect(transaction.signedAmount == -42.50)
        #expect(transaction.budgetImpact == 42.50)
    }

    @Test func refundReversesBudgetImpact() {
        let transaction = Transaction(
            amount: 12,
            type: .refund
        )

        #expect(transaction.signedAmount == 12)
        #expect(transaction.budgetImpact == -12)
    }

    @Test func incomeDoesNotConsumeBudget() {
        let transaction = Transaction(
            amount: 100,
            type: .income
        )

        #expect(transaction.signedAmount == 100)
        #expect(transaction.budgetImpact == 0)
    }

    @Test func budgetCalculatesRemainingAmountAndOverflow() {
        let budget = Budget(limit: 100)
        budget.transactions = [
            Transaction(amount: 80, type: .expense, budget: budget),
            Transaction(amount: 30, type: .expense, budget: budget)
        ]

        #expect(budget.spentAmount == 110)
        #expect(budget.remainingAmount == -10)
        #expect(budget.isOverBudget)
        #expect(budget.exceededAmount == 10)
    }

    @Test func negativeTransactionAmountsAreNormalized() {
        let transaction = Transaction(
            amount: -25,
            type: .expense
        )

        #expect(transaction.signedAmount == -25)
        #expect(transaction.budgetImpact == 25)
    }

    @Test func refundsCanOffsetExpenses() {
        let budget = Budget(limit: 100)
        budget.transactions = [
            Transaction(amount: 75, type: .expense, budget: budget),
            Transaction(amount: 20, type: .refund, budget: budget)
        ]

        #expect(budget.spentAmount == 55)
        #expect(budget.remainingAmount == 45)
        #expect(!budget.isOverBudget)
    }

    @Test func unlimitedBudgetHasNoRemainingAmount() {
        let budget = Budget(limit: 0)

        #expect(budget.remainingAmount == nil)
        #expect(!budget.isOverBudget)
        #expect(budget.visualProgress == 0)
    }

    @Test func budgetSpendingIsLimitedToSelectedMonth() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let january = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15))!
        let february = calendar.date(from: DateComponents(year: 2026, month: 2, day: 15))!
        let budget = Budget(limit: 200)
        budget.transactions = [
            Transaction(amount: 40, date: january, type: .expense, budget: budget),
            Transaction(amount: 60, date: february, type: .expense, budget: budget)
        ]

        #expect(budget.spentAmount(in: january, calendar: calendar) == 40)
        #expect(budget.spentAmount(in: february, calendar: calendar) == 60)
    }

    @Test func supportedCurrenciesHaveStableCodes() {
        #expect(AppCurrency.eur.rawValue == "EUR")
        #expect(AppCurrency.usd.rawValue == "USD")
        #expect(AppCurrency.gbp.rawValue == "GBP")
        #expect(AppCurrency.chf.rawValue == "CHF")
    }
}
