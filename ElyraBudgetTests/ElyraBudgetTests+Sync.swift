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
import CloudKit
import CoreData
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func runtimeConfigurationDisablesCloudKitForXCTestArguments() {
        #expect(
            !AppRuntimeConfiguration.isCloudKitEnabled(
                environment: [:],
                arguments: ["ElyraBudget", "-XCTest"]
            )
        )
    }

    @Test func runtimeConfigurationHonorsExplicitLocalStorageOverride() {
        #expect(
            !AppRuntimeConfiguration.isCloudKitEnabled(
                environment: ["ELYRA_BUDGET_USE_CLOUDKIT": "NO"],
                arguments: []
            )
        )
    }

    @Test func sharedAllocationMonthKeySurvivesTimeZoneChanges() {
        let key = "2026-10"
        let canonicalDate = CloudKitSharedAreaService.canonicalMonthStart(for: key)
        #expect(canonicalDate != nil)

        var westernCalendar = Calendar(identifier: .gregorian)
        westernCalendar.timeZone = TimeZone(identifier: "Etc/GMT+12")!
        var easternCalendar = Calendar(identifier: .gregorian)
        easternCalendar.timeZone = TimeZone(identifier: "Pacific/Kiritimati")!

        #expect(CloudKitSharedAreaService.monthKey(for: canonicalDate!, calendar: westernCalendar) == key)
        #expect(CloudKitSharedAreaService.monthKey(for: canonicalDate!, calendar: easternCalendar) == key)
        #expect(CloudKitSharedAreaService.canonicalMonthStart(for: "2026-13") == nil)
    }

    @Test func cloudKitSyncMonitorDisablesItselfForLocalTestStorage() {
        let monitor = CloudKitSyncMonitor(environment: ["ELYRA_BUDGET_USE_CLOUDKIT": "NO"])

        #expect(monitor.status == .unavailable)
        #expect(monitor.lastSyncDate == nil)
    }

    @Test func cloudKitSyncMonitorReportsSyncFailure() {
        let monitor = CloudKitSyncMonitor(environment: ["ELYRA_BUDGET_USE_CLOUDKIT": "YES"])

        monitor.handle(
            type: .export,
            isFinished: false,
            succeeded: false,
            error: nil
        )
        #expect(monitor.status == .syncing)

        monitor.handle(
            type: .export,
            isFinished: true,
            succeeded: false,
            error: NSError(domain: "CloudKit", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Test synchronization failed"
            ])
        )

        #expect(monitor.status == .failed)
        #expect(monitor.errorMessage == "Test synchronization failed")
    }

    @Test func cloudKitSyncMonitorRecordsSuccessfulSync() {
        let monitor = CloudKitSyncMonitor(environment: ["ELYRA_BUDGET_USE_CLOUDKIT": "YES"])

        monitor.handle(
            type: .import,
            isFinished: true,
            succeeded: true,
            error: nil
        )

        #expect(monitor.status == .succeeded)
        #expect(monitor.lastSyncDate != nil)
        #expect(monitor.errorMessage == nil)
    }

    @Test func sharedAllocationUsesLogicalMonthKey() {
        let calendar = Calendar.current
        let firstDay = calendar.date(from: DateComponents(year: 2026, month: 9, day: 1))!
        let lastDay = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30))!

        #expect(CloudKitSharedAreaService.allocationKey(for: firstDay) == "2026-09")
        #expect(
            CloudKitSharedAreaService.allocationKey(for: firstDay)
                == CloudKitSharedAreaService.allocationKey(for: lastDay)
        )
    }

    @Test func deterministicIDIsStableAndDistinct() {
        let first = DeterministicID.uuid(for: "fixedcost-booking|A|2026-11-1")
        #expect(first == DeterministicID.uuid(for: "fixedcost-booking|A|2026-11-1"))
        #expect(first != DeterministicID.uuid(for: "fixedcost-booking|A|2026-12-1"))
        #expect(first != DeterministicID.uuid(for: "fixedcost-booking|B|2026-11-1"))
    }

    @Test @MainActor func mergeSurvivesDuplicateMonthlyAllocations() throws {
        let group = BudgetGroup(name: "Doppelt")
        let month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
        group.monthlyAllocations = [
            BudgetGroupMonthlyAllocation(monthStart: month, amount: 100, group: group),
            BudgetGroupMonthlyAllocation(monthStart: month, amount: 200, group: group)
        ]

        let snapshot = SharedBudgetAreaSnapshot(group: group)
        let merged = snapshot.merged(with: SharedBudgetAreaSnapshot(group: group))

        #expect(merged.allocations.count == 1)
    }

    @Test func smallSharedSnapshotStaysPlainJSONForOlderAppVersions() throws {
        let group = BudgetGroup(name: "Klein")
        group.transactions = [Transaction(title: "Kaffee", amount: 3, group: group)]

        let encoded = try SharedBudgetAreaSnapshot(group: group).encodedData()

        #expect(encoded.first == UInt8(ascii: "{"))
        #expect(try SharedBudgetAreaSnapshot.decode(encoded).transactions.count == 1)
    }

    @Test func oversizedSharedSnapshotIsCompressedInsteadOfRejected() throws {
        let group = BudgetGroup(name: "Gross")
        group.transactions = (0..<4_000).map { index in
            Transaction(
                title: "Einkauf Nummer \(index) mit einer ziemlich langen Beschreibung",
                amount: Decimal(index),
                group: group
            )
        }

        let snapshot = SharedBudgetAreaSnapshot(group: group)
        let rawSize = try JSONEncoder().encode(snapshot).count
        #expect(rawSize > 900 * 1024)

        let encoded = try snapshot.encodedData()
        #expect(encoded.count <= 900 * 1024)
        #expect(encoded.first != UInt8(ascii: "{"))

        let decoded = try SharedBudgetAreaSnapshot.decode(encoded)
        #expect(decoded.transactions.count == 4_000)
    }

    @Test func quotaExceededProducesReadableMessage() {
        let error = CKError(.quotaExceeded)
        let message = CloudKitSharedAreaService.userMessage(for: error, groupID: nil)
        #expect(message.contains("iCloud-Speicher"))
        #expect(message.contains("voll"))
    }

    @Test func sharedSnapshotStoresReceiptReferenceInsteadOfReceiptBytes() throws {
        let group = BudgetGroup(name: "Geteilt")
        let transaction = Transaction(title: "Beleg", amount: 12, group: group)
        transaction.receiptData = Data(repeating: 1, count: 4_096)
        group.transactions = [transaction]

        let snapshot = SharedBudgetAreaSnapshot(group: group)
        let encoded = try snapshot.encodedData()
        let decoded = try SharedBudgetAreaSnapshot.decode(encoded)

        #expect(decoded.transactions.first?.receiptRecordName == "receipt-\(transaction.id.uuidString)")
        #expect(decoded.transactions.first?.receiptData == nil)
        #expect(encoded.count < 4_096)

        let legacyTransaction = Transaction(title: "Legacy-Beleg", amount: 4, group: group)
        legacyTransaction.receiptFilename = "legacy-receipt.jpg"
        group.transactions = [transaction, legacyTransaction]
        let legacySnapshot = SharedBudgetAreaSnapshot(group: group)
        #expect(legacySnapshot.transactions.contains { $0.id == legacyTransaction.id && $0.receiptRecordName != nil })

        transaction.receiptRecordName = "receipt-\(transaction.id.uuidString)"
        transaction.receiptData = nil
        transaction.receiptFilename = nil
        let unavailableAssetSnapshot = SharedBudgetAreaSnapshot(group: group)
        #expect(unavailableAssetSnapshot.transactions.first { $0.id == transaction.id }?.receiptRecordName == "receipt-\(transaction.id.uuidString)")
    }

    @Test @MainActor func localDeletionCreatesPersistentSharedAreaTombstone() throws {
        let container = try ModelContainer(
            for: SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let groupID = UUID()
        let sharedKey = "elyraBudget.cloudKitSharedArea.\(groupID.uuidString)"
        let tombstoneKey = "elyraBudget.cloudKitSharedAreaTombstones.\(groupID.uuidString)"
        UserDefaults.standard.set(true, forKey: sharedKey)
        defer {
            UserDefaults.standard.removeObject(forKey: sharedKey)
            UserDefaults.standard.removeObject(forKey: tombstoneKey)
        }

        CloudKitSharedAreaService.prepareDeletion(
            key: "deleted-transaction",
            kind: .transaction,
            groupID: groupID,
            modelContext: context
        )
        try context.save()
        CloudKitSharedAreaService.finalizeDeletion(
            key: "deleted-transaction",
            kind: .transaction,
            groupID: groupID
        )

        let records = try context.fetch(FetchDescriptor<SharedBudgetAreaTombstoneRecord>())
        #expect(records.count == 1)
        #expect(records.first?.groupID == groupID)
        #expect(records.first?.key == "deleted-transaction")
        #expect(records.first?.kindRawValue == SharedBudgetAreaRecordKind.transaction.rawValue)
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

    @Test func switchedAccountEndsICloudAtTheNextLaunch() {
        let environment = ["ELYRA_BUDGET_USE_CLOUDKIT": "YES"]
        #expect(CloudKitSyncMonitor(environment: environment, accountSwitched: false).isCloudKitEnabled)
        #expect(!CloudKitSyncMonitor(environment: environment, accountSwitched: true).isCloudKitEnabled)

        #expect(AppRuntimeConfiguration.waitsForRestart(switched: true, switchedAtLaunch: false))
        #expect(!AppRuntimeConfiguration.waitsForRestart(switched: true, switchedAtLaunch: true))
        #expect(!AppRuntimeConfiguration.waitsForRestart(switched: false, switchedAtLaunch: false))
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
    @Test func replacedOwnerZoneIsRecognizedAfterOwnershipTransfer() {
        let groupID = UUID()
        let key = "elyraBudget.cloudKitOwnershipTransfer." + groupID.uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }

        #expect(!CloudKitSharedAreaService.isReplacedOwnerZone(ownerName: "_sophie", for: groupID))
        UserDefaults.standard.set("_sophie", forKey: key)
        #expect(CloudKitSharedAreaService.isReplacedOwnerZone(ownerName: "_sophie", for: groupID))
        #expect(!CloudKitSharedAreaService.isReplacedOwnerZone(ownerName: "_other", for: groupID))
    }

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
