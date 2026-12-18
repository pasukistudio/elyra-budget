//
//  ElyraBudgetTests.swift
//  ElyraBudgetTests
//
//  Created by Pascal Smigielski on 04.08.26.
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func runtimeConfigurationUsesTemporaryStoreForXCTestArguments() {
        #expect(
            !AppRuntimeConfiguration.usesPersistentStore(
                environment: [:],
                arguments: ["ElyraBudget", "-XCTest"]
            )
        )
    }

    @Test func runtimeConfigurationHonorsExplicitPersistentStoreOverride() {
        #expect(
            AppRuntimeConfiguration.usesPersistentStore(
                environment: ["ELYRA_BUDGET_USE_CLOUDKIT": "YES"],
                arguments: ["-XCTest"]
            )
        )
    }

    @Test func runtimeConfigurationHonorsExplicitLocalStorageOverride() {
        #expect(
            !AppRuntimeConfiguration.usesPersistentStore(
                environment: ["ELYRA_BUDGET_USE_CLOUDKIT": "NO"],
                arguments: []
            )
        )
    }

    @Test func sharedAllocationMonthKeySurvivesTimeZoneChanges() {
        let key = "2026-10"
        let canonicalDate = AllocationMonthKey.canonicalMonthStart(for: key)
        #expect(canonicalDate != nil)

        var westernCalendar = Calendar(identifier: .gregorian)
        westernCalendar.timeZone = TimeZone(identifier: "Etc/GMT+12")!
        var easternCalendar = Calendar(identifier: .gregorian)
        easternCalendar.timeZone = TimeZone(identifier: "Pacific/Kiritimati")!

        #expect(AllocationMonthKey.monthKey(for: canonicalDate!, calendar: westernCalendar) == key)
        #expect(AllocationMonthKey.monthKey(for: canonicalDate!, calendar: easternCalendar) == key)
        #expect(AllocationMonthKey.canonicalMonthStart(for: "2026-13") == nil)
    }

    @Test func sharedAllocationUsesLogicalMonthKey() {
        let calendar = Calendar.current
        let firstDay = calendar.date(from: DateComponents(year: 2026, month: 9, day: 1))!
        let lastDay = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30))!

        #expect(AllocationMonthKey.storedMonthKey(for: firstDay) == "2026-09")
        #expect(
            AllocationMonthKey.storedMonthKey(for: firstDay)
                == AllocationMonthKey.storedMonthKey(for: lastDay)
        )
    }

    @Test func deterministicIDIsStableAndDistinct() {
        let first = DeterministicID.uuid(for: "fixedcost-booking|A|2026-11-1")
        #expect(first == DeterministicID.uuid(for: "fixedcost-booking|A|2026-11-1"))
        #expect(first != DeterministicID.uuid(for: "fixedcost-booking|A|2026-12-1"))
        #expect(first != DeterministicID.uuid(for: "fixedcost-booking|B|2026-11-1"))
    }
}

@MainActor
extension ElyraBudgetTests {
    @Test func duplicateCleanerMergesChildrenIntoNewestCopy() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext

        let older = BudgetGroup(name: "Alt", iconName: "person.fill")
        older.updatedAt = Date(timeIntervalSince1970: 100)
        let newer = BudgetGroup(name: "Neu", iconName: "person.fill")
        newer.id = older.id
        newer.updatedAt = Date(timeIntervalSince1970: 200)
        context.insert(older)
        context.insert(newer)

        let budget = Budget(name: "Essen", iconName: "cart.fill", iconColorHex: "#FF9500", limit: 100, group: older)
        context.insert(budget)
        try context.save()

        let removed = try DuplicateRecordCleaner.run(in: context)

        let groups = try context.fetch(FetchDescriptor<BudgetGroup>())
        #expect(removed == 1)
        #expect(groups.count == 1)
        #expect(groups.first?.name == "Neu")
        #expect(budget.group === groups.first)
    }
}

@MainActor
extension ElyraBudgetTests {
    /// The copy the account sync creates is newer and has no receipt.
    @Test func duplicateCleanerKeepsAReceiptOnlyTheOlderCopyHas() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext

        let older = Transaction(title: "Einkauf", amount: 12)
        older.updatedAt = Date(timeIntervalSince1970: 100)
        older.receiptData = Data([1, 2, 3])
        older.receiptFilename = "beleg.jpg"
        let newer = Transaction(title: "Einkauf", amount: 12)
        newer.id = older.id
        newer.updatedAt = Date(timeIntervalSince1970: 200)
        context.insert(older)
        context.insert(newer)
        try context.save()

        #expect(try DuplicateRecordCleaner.run(in: context) == 1)

        let left = try context.fetch(FetchDescriptor<Transaction>())
        #expect(left.count == 1)
        #expect(left.first?.updatedAt == Date(timeIntervalSince1970: 200))
        #expect(left.first?.receiptData == Data([1, 2, 3]))
        #expect(left.first?.receiptFilename == "beleg.jpg")
    }
}

extension ElyraBudgetTests {
    @Test func receiptImagesAreDownscaledForSync() throws {
        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 3_000, height: 2_000))
        let original = renderer.jpegData(withCompressionQuality: 1) { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3_000, height: 2_000))
        }
        let reduced = try #require(
            TransactionReceiptService.downscaledImageData(original, maxPixelSize: 1_600, quality: 0.7)
        )
        #expect(reduced.count < original.count)
        #endif
        #expect(TransactionReceiptService.downscaledImageData(Data("%PDF-1.4".utf8), maxPixelSize: 1_600, quality: 0.7) == nil)
    }
}

extension ElyraBudgetTests {
    @Test @MainActor func capturedPhotoIsStoredAsJPEGReceipt() throws {
        let jpeg = Data([0xFF, 0xD8, 1, 2, 3])
        let photo = try TransactionReceiptService.importPhoto(jpeg, date: Date(timeIntervalSince1970: 1_800_000_000))
        defer { TransactionReceiptService.url(for: photo.filename).map { try? FileManager.default.removeItem(at: $0) } }

        #expect(photo.filename.hasSuffix("-Beleg-2027-01-15.jpg"))
        #expect(TransactionReceiptService.displayName(for: photo.filename) == "Beleg-2027-01-15.jpg")
        #expect(TransactionReceiptService.displayName(for: "Rechnung-Mai.pdf") == "Rechnung-Mai.pdf")
        #expect(photo.data == jpeg)
        #expect(TransactionReceiptService.data(for: photo.filename) == jpeg)
    }
}
