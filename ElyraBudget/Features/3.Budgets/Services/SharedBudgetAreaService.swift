import CryptoKit
import Foundation
import CloudKit
import SwiftData
import os

@MainActor
final class CloudKitSharedAreaService {
    static let shared = CloudKitSharedAreaService()

    static let containerIdentifier = "iCloud.de.pasukistudio.elyrabudget"
    let container = CKContainer(identifier: containerIdentifier)
    let zoneID = CKRecordZone.ID(zoneName: "SharedBudgetAreas", ownerName: CKCurrentUserDefaultName)
    static let sharedAreaPrefix = "elyraBudget.cloudKitSharedArea."
    private static let changeTagKeyPrefix = "elyraBudget.cloudKitSharedAreaChangeTag."
    private let sharedAreaOwnerPrefix = "elyraBudget.cloudKitSharedAreaOwner."
    private let sharedAreaLastSyncPrefix = "elyraBudget.cloudKitSharedAreaLastSync."
    private static let tombstoneRetention: TimeInterval = 180 * 24 * 60 * 60

    private init() {}

    /// Adds the tombstone to the same ModelContext transaction as the delete.
    /// Call `finalizeDeletion` only after that transaction has been saved.
    static func prepareDeletion(
        key: String,
        kind: SharedBudgetAreaRecordKind,
        groupID: UUID,
        modelContext: ModelContext
    ) {
        guard isShared(groupID: groupID) else { return }
        prepareDeletion(
            SharedBudgetAreaTombstone(key: key, kind: kind, deletedAt: .now),
            groupID: groupID,
            modelContext: modelContext
        )
    }

    static func finalizeDeletion(
        key: String,
        kind: SharedBudgetAreaRecordKind,
        groupID: UUID
    ) {
        guard isShared(groupID: groupID) else { return }
        finalizeDeletion(
            SharedBudgetAreaTombstone(key: key, kind: kind, deletedAt: .now),
            groupID: groupID
        )
    }

    private static func prepareDeletion(
        _ tombstone: SharedBudgetAreaTombstone,
        groupID: UUID,
        modelContext: ModelContext
    ) {
        do {
            let records = try modelContext.fetch(
                    FetchDescriptor<SharedBudgetAreaTombstoneRecord>(
                        predicate: #Predicate {
                            $0.groupID == groupID
                            && $0.key == tombstone.key
                            && $0.kindRawValue == tombstone.kind.rawValue
                        }
                    )
            )
            if let existing = records.max(by: { $0.deletedAt < $1.deletedAt }) {
                if tombstone.deletedAt > existing.deletedAt {
                    existing.deletedAt = tombstone.deletedAt
                }
            } else {
                modelContext.insert(
                    SharedBudgetAreaTombstoneRecord(
                        groupID: groupID,
                        key: tombstone.key,
                        kind: tombstone.kind,
                        deletedAt: tombstone.deletedAt
                    )
                )
            }
        } catch {
            AppLogger.persistence.error("Lokaler Lösch-Tombstone konnte nicht gespeichert werden: \(error.localizedDescription)")
            // Keep a tombstone in the same context even if the lookup failed.
            // The surrounding save then either persists the deletion and its
            // tombstone together or fails without finalizing the in-memory
            // deletion marker.
            modelContext.insert(
                SharedBudgetAreaTombstoneRecord(
                    groupID: groupID,
                    key: tombstone.key,
                    kind: tombstone.kind,
                    deletedAt: tombstone.deletedAt
                )
            )
        }
    }

    private static func finalizeDeletion(
        _ tombstone: SharedBudgetAreaTombstone,
        groupID: UUID
    ) {
        SharedBudgetAreaDeletionStore.record(tombstone, for: groupID)
    }

    /// Rehydrates local deletion metadata from the synchronized SwiftData
    /// store before a snapshot is created.
    static func hydrateDeletionStore(modelContext: ModelContext) {
        do {
            let records = try modelContext.fetch(FetchDescriptor<SharedBudgetAreaTombstoneRecord>())
            for record in records.sorted(by: { $0.deletedAt < $1.deletedAt }) {
                guard let kind = SharedBudgetAreaRecordKind(rawValue: record.kindRawValue) else { continue }
                SharedBudgetAreaDeletionStore.record(
                    SharedBudgetAreaTombstone(key: record.key, kind: kind, deletedAt: record.deletedAt),
                    for: record.groupID
                )
            }
        } catch {
            AppLogger.persistence.error("Shared-Area-Löschinformationen konnten nicht geladen werden: \(error.localizedDescription)")
        }
    }

    /// Removes duplicate tombstones and tombstones for shared areas that have
    /// been gone for a long time. Active shared areas retain all tombstones so
    /// an offline participant cannot resurrect a deleted record.
    static func cleanupDeletionStore(modelContext: ModelContext) {
        let cutoff = Date().addingTimeInterval(-tombstoneRetention)
        do {
            let records = try modelContext.fetch(FetchDescriptor<SharedBudgetAreaTombstoneRecord>())
            var newestByKey: [String: SharedBudgetAreaTombstoneRecord] = [:]
            var groupsWithoutRetainedTombstones = Set<UUID>()
            var changed = false

            for record in records {
                if !isShared(groupID: record.groupID), record.deletedAt < cutoff {
                    modelContext.delete(record)
                    changed = true
                    continue
                }

                let key = "\(record.groupID.uuidString)|\(record.kindRawValue)|\(record.key)"
                if let existing = newestByKey[key] {
                    if existing.deletedAt >= record.deletedAt {
                        modelContext.delete(record)
                    } else {
                        modelContext.delete(existing)
                        newestByKey[key] = record
                    }
                    changed = true
                } else {
                    newestByKey[key] = record
                }
            }

            for groupID in Set(records.map(\.groupID)) {
                let remaining = records.filter {
                    $0.groupID == groupID && $0.deletedAt >= cutoff
                }
                if remaining.isEmpty && !isShared(groupID: groupID) {
                    groupsWithoutRetainedTombstones.insert(groupID)
                }
            }

            if changed { try modelContext.save() }
            for groupID in groupsWithoutRetainedTombstones {
                SharedBudgetAreaDeletionStore.remove(for: groupID)
            }
            hydrateDeletionStore(modelContext: modelContext)
        } catch {
            modelContext.rollback()
            AppLogger.persistence.error("Shared-Area-Löschinformationen konnten nicht bereinigt werden: \(error.localizedDescription)")
        }
    }

    static func markSharedAreaUnavailable(groupID: UUID) {
        clearSharedAreaMetadata(for: groupID)
        clearPendingDeletion(for: groupID)
        clearUnavailableFailureCount(for: groupID)
    }

    /// Returns true only after repeated not-found responses. CloudKit can
    /// briefly report an unavailable zone while a share is still converging;
    /// one transient response must not hide a user's shared budget.
    static func noteSharedAreaUnavailable(groupID: UUID) -> Bool {
        let key = sharedAreaUnavailableKey(for: groupID)
        let count = UserDefaults.standard.integer(forKey: key) + 1
        UserDefaults.standard.set(count, forKey: key)
        return count >= 3
    }

    static func allocationKey(for monthStart: Date) -> String {
        monthKey(for: monthStart)
    }

    /// Kept only for reading tombstones written by older app versions.
    static func legacyAllocationKey(for monthStart: Date) -> String {
        let normalized = Calendar.current.dateInterval(of: .month, for: monthStart)?.start ?? monthStart
        return String(normalized.timeIntervalSince1970)
    }

    /// A locale-independent logical key for merging month allocations. The
    /// creator's calendar determines the logical month once; that key then
    /// travels in the payload and is used by every receiving device.
    static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", components.year ?? 0, components.month ?? 0)
    }

    /// Produces a date that remains in the same logical month worldwide.
    /// Noon UTC avoids falling into the previous or next month for all
    /// currently supported civil time zones.
    static func canonicalMonthStart(for monthKey: String) -> Date? {
        let components = monthKey.split(separator: "-", omittingEmptySubsequences: false)
        guard components.count == 2,
              let year = Int(components[0]),
              let month = Int(components[1]),
              (1...12).contains(month) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12))
    }

    static func isShared(groupID: UUID) -> Bool {
        UserDefaults.standard.bool(forKey: "elyraBudget.cloudKitSharedArea." + groupID.uuidString)
    }

    /// Returns whether this device owns the shared CloudKit area. Areas created
    /// before ownership metadata was stored are treated as owned locally, which
    /// matches the existing deletion behaviour for those legacy areas.
    static func isSharedAreaOwner(groupID: UUID) -> Bool {
        guard isShared(groupID: groupID) else { return false }
        let ownerName = UserDefaults.standard.string(forKey: sharedAreaOwnerKeyStatic(for: groupID))
        return ownerName == nil || ownerName == CKCurrentUserDefaultName
    }

    /// Marks an intentionally removed shared area as suppressed immediately.
    /// The CloudKit delete is retried separately so a transient network error
    /// cannot make the area reappear during the next discovery pass.
    static func suppressSharedArea(groupID: UUID) {
        let ownerName = UserDefaults.standard.string(forKey: sharedAreaOwnerKeyStatic(for: groupID))
        clearSharedAreaMetadata(for: groupID)
        clearUnavailableFailureCount(for: groupID)
        if let ownerName {
            UserDefaults.standard.set(ownerName, forKey: sharedAreaOwnerKeyStatic(for: groupID))
        }
        UserDefaults.standard.set(
            true,
            forKey: "elyraBudget.cloudKitSharedAreaPendingDeletion." + groupID.uuidString
        )
    }

    /// Disconnects restored local data from old sharing metadata without
    /// deleting anything from CloudKit. A restore must not silently publish
    /// restored records into an existing shared area.
    static func isolateSharedAreasAfterRestore(restoredGroupIDs: Set<UUID>) {
        let defaults = UserDefaults.standard
        let previousSharedIDs = defaults.dictionaryRepresentation().keys.compactMap { key -> UUID? in
            guard key.hasPrefix(Self.sharedAreaPrefix) else { return nil }
            return UUID(uuidString: String(key.dropFirst(Self.sharedAreaPrefix.count)))
        }

        for groupID in Set(previousSharedIDs).union(restoredGroupIDs) {
            clearSharedAreaMetadata(for: groupID)
            clearPendingDeletion(for: groupID)
            clearUnavailableFailureCount(for: groupID)
            SharedBudgetAreaDeletionStore.remove(for: groupID)
        }

        let tombstonePrefix = "elyraBudget.cloudKitSharedAreaTombstones."
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(tombstonePrefix) {
            defaults.removeObject(forKey: key)
        }

        // A pending invitation belongs to the pre-restore local state and
        // must not be imported into the restored store automatically.
        defaults.removeObject(forKey: "elyraBudget.pendingCloudKitShare.recordName")
        defaults.removeObject(forKey: "elyraBudget.pendingCloudKitShare.zoneName")
        defaults.removeObject(forKey: "elyraBudget.pendingCloudKitShare.ownerName")
        defaults.removeObject(forKey: "elyraBudget.pendingCloudKitShare.failed")
    }

    static func retryPendingSharedAreaDeletions() async {
        let prefix = "elyraBudget.cloudKitSharedAreaPendingDeletion."
        let pendingIDs = UserDefaults.standard.dictionaryRepresentation().keys.compactMap { key -> UUID? in
            guard key.hasPrefix(prefix), UserDefaults.standard.bool(forKey: key) else { return nil }
            return UUID(uuidString: String(key.dropFirst(prefix.count)))
        }
        for groupID in pendingIDs {
            do {
                try await deleteSharedArea(groupID: groupID)
            } catch {
                AppLogger.persistence.error(
                    "Ausstehende Löschung eines geteilten Bereichs fehlgeschlagen: \(error.localizedDescription)"
                )
            }
        }
    }

    static func deleteSharedArea(groupID: UUID) async throws {
        guard isShared(groupID: groupID) || UserDefaults.standard.bool(
            forKey: "elyraBudget.cloudKitSharedAreaPendingDeletion." + groupID.uuidString
        ) || UserDefaults.standard.string(
            forKey: sharedAreaOwnerKeyStatic(for: groupID)
        ) != nil else { return }
        let ownerName = UserDefaults.standard.string(forKey: sharedAreaOwnerKeyStatic(for: groupID))
            ?? CKCurrentUserDefaultName
        guard ownerName == CKCurrentUserDefaultName else {
            // A participant cannot delete the owner's CloudKit root record.
            // Suppress the local copy and leave the invitation intact.
            clearSharedAreaMetadata(for: groupID)
            clearPendingDeletion(for: groupID)
            return
        }
        let (database, recordID) = databaseAndRecordIDStatic(for: groupID)

        let root: CKRecord
        do {
            root = try await shared.retryingCloudKitOperation {
                try await database.record(for: recordID)
            }
        } catch let error as CKError where error.code == .unknownItem {
            clearSharedAreaMetadata(for: groupID)
            clearPendingDeletion(for: groupID)
            return
        }

        var recordIDs = [recordID]
        if let shareReference = root.share {
            recordIDs.append(shareReference.recordID)
        }
        try await shared.retryingCloudKitOperation {
            try await deleteRecordsChecked(recordIDs, in: database)
        }
        clearSharedAreaMetadata(for: groupID)
        clearPendingDeletion(for: groupID)
    }

    private static func sharedAreaOwnerKeyStatic(for groupID: UUID) -> String {
        "elyraBudget.cloudKitSharedAreaOwner." + groupID.uuidString
    }

    private static func databaseAndRecordIDStatic(for groupID: UUID) -> (CKDatabase, CKRecord.ID) {
        let ownerName = UserDefaults.standard.string(forKey: sharedAreaOwnerKeyStatic(for: groupID)) ?? CKCurrentUserDefaultName
        let zoneID = CKRecordZone.ID(zoneName: "SharedBudgetAreas", ownerName: ownerName)
        let database: CKDatabase = ownerName == CKCurrentUserDefaultName
            ? shared.container.privateCloudDatabase
            : shared.container.sharedCloudDatabase
        return (database, CKRecord.ID(recordName: groupID.uuidString, zoneID: zoneID))
    }

    private static func clearSharedAreaMetadata(for groupID: UUID) {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "elyraBudget.cloudKitSharedArea." + groupID.uuidString)
        defaults.removeObject(forKey: sharedAreaOwnerKeyStatic(for: groupID))
        defaults.removeObject(forKey: "elyraBudget.cloudKitSharedAreaLastSync." + groupID.uuidString)
        defaults.removeObject(forKey: changeTagKeyPrefix + groupID.uuidString)
        defaults.removeObject(forKey: "elyraBudget.cloudKitReceiptDigests." + groupID.uuidString)
        defaults.set(true, forKey: "elyraBudget.cloudKitSharedAreaSuppressed." + groupID.uuidString)
    }

    private static func clearPendingDeletion(for groupID: UUID) {
        UserDefaults.standard.removeObject(
            forKey: "elyraBudget.cloudKitSharedAreaPendingDeletion." + groupID.uuidString
        )
    }

    private static func sharedAreaUnavailableKey(for groupID: UUID) -> String {
        "elyraBudget.cloudKitSharedAreaUnavailable." + groupID.uuidString
    }

    private static func clearUnavailableFailureCount(for groupID: UUID) {
        UserDefaults.standard.removeObject(forKey: sharedAreaUnavailableKey(for: groupID))
    }

    func prepareShare(for group: BudgetGroup) async throws -> CKShare {
        UserDefaults.standard.removeObject(
            forKey: "elyraBudget.cloudKitSharedAreaSuppressed." + group.id.uuidString
        )
        Self.clearPendingDeletion(for: group.id)
        let database = container.privateCloudDatabase
        let zone = CKRecordZone(zoneID: zoneID)
        _ = try await database.modifyRecordZones(saving: [zone], deleting: [])

        let recordID = CKRecord.ID(recordName: group.id.uuidString, zoneID: zoneID)
        let root: CKRecord
        do {
            root = try await database.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            root = CKRecord(recordType: "SharedBudgetArea", recordID: recordID)
        }

        let localSnapshot = SharedBudgetAreaSnapshot(group: group)
        let snapshot: SharedBudgetAreaSnapshot
        if let remoteData = root["payload"] as? Data,
           let remoteSnapshot = try? SharedBudgetAreaSnapshot.decode(remoteData) {
            // Re-opening the sharing UI must not publish a stale local graph
            // over edits that were already made by the other participant.
            snapshot = remoteSnapshot.merged(with: localSnapshot)
        } else {
            snapshot = localSnapshot
        }

        root["groupID"] = group.id.uuidString as CKRecordValue
        root["name"] = snapshot.group.name as CKRecordValue
        root["payload"] = try snapshot.encodedData() as CKRecordValue
        root["updatedAt"] = Date() as CKRecordValue

        let share: CKShare
        if let shareReference = root.share {
            guard let existingShare = try await database.record(for: shareReference.recordID) as? CKShare else {
                throw SharedBudgetAreaError.invalidShareRecord
            }
            share = existingShare
        } else {
            share = CKShare(rootRecord: root)
            share[CKShare.SystemFieldKey.title] = snapshot.group.name as CKRecordValue
            share.publicPermission = .none
        }

        let syncDate = Date()
        root["updatedAt"] = syncDate as CKRecordValue
        let (receiptRecords, receiptDigestUpdates) = try makeReceiptRecords(
            for: group,
            snapshot: snapshot,
            root: root
        )
        defer { cleanupReceiptRecords(receiptRecords) }
        // The share's root must exist before children can reference it as
        // parent, so here the root is saved first. Hydration tolerates the
        // short window in which a receipt record is still missing.
        try await Self.saveRecordsChecked([root, share], in: database)
        try await Self.saveReceiptRecordsChecked(receiptRecords, in: database)
        storeReceiptDigests(receiptDigestUpdates, for: group.id)
        UserDefaults.standard.set(true, forKey: sharedAreaKey(for: group.id))
        UserDefaults.standard.set(zoneID.ownerName, forKey: sharedAreaOwnerKey(for: group.id))
        setLastSyncDate(syncDate, for: group.id)
        await registerChangeSubscriptionsIfNeeded()
        return share
    }

    // MARK: - Ownership transfer

    private static func ownershipTransferKey(for groupID: UUID) -> String {
        "elyraBudget.cloudKitOwnershipTransfer." + groupID.uuidString
    }

    /// True for a shared zone that belongs to the previous owner of an area
    /// this device has taken over. Discovery must not switch back to it.
    static func isReplacedOwnerZone(ownerName: String, for groupID: UUID) -> Bool {
        UserDefaults.standard.string(forKey: ownershipTransferKey(for: groupID)) == ownerName
    }

    /// Moves a shared area to this account: the area is stored in this
    /// account's iCloud and counts against its storage. Useful when the
    /// current owner's iCloud storage is full. Call before `prepareShare`;
    /// afterwards the other person has to accept a new invitation, which
    /// also frees the storage of the old area.
    func beginOwnershipTransfer(group: BudgetGroup, modelContext: ModelContext) async throws {
        let groupID = group.id
        guard Self.isShared(groupID: groupID), !Self.isSharedAreaOwner(groupID: groupID) else { return }
        let defaults = UserDefaults.standard
        let previousOwner = defaults.string(forKey: sharedAreaOwnerKey(for: groupID))

        // Start from the newest server state so the new area is complete.
        do {
            try await pullSharedArea(group: group, modelContext: modelContext)
        } catch {
            // A full owner storage only blocks uploads; the data was applied.
            guard Self.underlyingCloudKitError(in: error)?.code == .quotaExceeded else { throw error }
        }

        if let previousOwner {
            defaults.set(previousOwner, forKey: Self.ownershipTransferKey(for: groupID))
        }
        defaults.removeObject(forKey: changeTagKey(for: groupID))
        defaults.removeObject(forKey: receiptDigestsKey(for: groupID))
        resumeUploads(for: groupID)
    }

    /// Called when this device accepts an area owned by somebody else. If this
    /// device used to own the same area, its old copy is removed from this
    /// account's iCloud so the storage is freed. Failures are logged only:
    /// the new area works without it.
    private func retireOwnedAreaIfReplaced(groupID: UUID, newOwnerName: String) async {
        let defaults = UserDefaults.standard
        let previousOwner = defaults.string(forKey: sharedAreaOwnerKey(for: groupID))
        let wasOwner = Self.isShared(groupID: groupID)
            && (previousOwner == nil || previousOwner == CKCurrentUserDefaultName)
        guard newOwnerName != CKCurrentUserDefaultName else { return }
        if wasOwner {
            let database = container.privateCloudDatabase
            let recordID = CKRecord.ID(recordName: groupID.uuidString, zoneID: zoneID)
            do {
                let root = try await retryingCloudKitOperation {
                    try await database.record(for: recordID)
                }
                var ids = [recordID]
                if let shareReference = root.share { ids.append(shareReference.recordID) }
                try await retryingCloudKitOperation {
                    try await Self.deleteRecordsChecked(ids, in: database)
                }
            } catch let error as CKError where error.code == .unknownItem {
                // Already gone.
            } catch {
                AppLogger.persistence.error(
                    "Alter geteilter Bereich konnte nicht entfernt werden: \(error.localizedDescription)"
                )
            }
        }
        if previousOwner != newOwnerName {
            defaults.removeObject(forKey: changeTagKey(for: groupID))
            defaults.removeObject(forKey: sharedAreaLastSyncKey(for: groupID))
            defaults.removeObject(forKey: receiptDigestsKey(for: groupID))
        }
        defaults.removeObject(forKey: Self.ownershipTransferKey(for: groupID))
        resumeUploads(for: groupID)
    }

    func importAcceptedShare(
        metadata: CKShare.Metadata,
        modelContext: ModelContext
    ) async throws -> BudgetGroup {
        guard let rootRecordID = metadata.hierarchicalRootRecordID else {
            throw SharedBudgetAreaError.invalidShareRecord
        }
        let record = try await fetchSharedRecord(recordID: rootRecordID)
        guard let data = record["payload"] as? Data else {
            throw SharedBudgetAreaError.unsupportedPayload
        }
        let remoteSnapshot = try SharedBudgetAreaSnapshot.decode(data)
        let localGroup = try modelContext.fetch(
            FetchDescriptor<BudgetGroup>(predicate: #Predicate { $0.id == remoteSnapshot.group.id })
        ).first
        let snapshot = localGroup.map {
            remoteSnapshot.merged(with: SharedBudgetAreaSnapshot(group: $0))
        } ?? remoteSnapshot
        let group = try snapshot.apply(to: modelContext)
        guard await hydrateReceiptAssets(
            for: snapshot,
            group: group,
            modelContext: modelContext,
            database: container.sharedCloudDatabase,
            zoneID: rootRecordID.zoneID
        ) else {
            throw SharedBudgetAreaError.receiptHydrationIncomplete
        }
        await retireOwnedAreaIfReplaced(
            groupID: group.id,
            newOwnerName: rootRecordID.zoneID.ownerName
        )
        UserDefaults.standard.removeObject(
            forKey: "elyraBudget.cloudKitSharedAreaSuppressed." + group.id.uuidString
        )
        UserDefaults.standard.set(true, forKey: sharedAreaKey(for: group.id))
        UserDefaults.standard.set(
            rootRecordID.zoneID.ownerName,
            forKey: sharedAreaOwnerKey(for: group.id)
        )
        setLastSyncDate(record["updatedAt"] as? Date ?? .now, for: group.id)
        return group
    }

    func importPendingShare(modelContext: ModelContext) async throws -> BudgetGroup? {
        let defaults = UserDefaults.standard
        guard let recordName = defaults.string(forKey: "elyraBudget.pendingCloudKitShare.recordName"),
              let zoneName = defaults.string(forKey: "elyraBudget.pendingCloudKitShare.zoneName"),
              let ownerName = defaults.string(forKey: "elyraBudget.pendingCloudKitShare.ownerName") else {
            return nil
        }

        let recordID = CKRecord.ID(
            recordName: recordName,
            zoneID: CKRecordZone.ID(zoneName: zoneName, ownerName: ownerName)
        )
        let record: CKRecord
        do {
            record = try await fetchSharedRecord(recordID: recordID)
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            // The invitation may have been revoked or its area deleted. Do
            // not let that stale pointer block discovery of newer invitations.
            clearPendingShareDefaults()
            return nil
        }
        guard let data = record["payload"] as? Data else {
            throw SharedBudgetAreaError.unsupportedPayload
        }
        let remoteSnapshot = try SharedBudgetAreaSnapshot.decode(data)
        let localGroup = try modelContext.fetch(
            FetchDescriptor<BudgetGroup>(predicate: #Predicate { $0.id == remoteSnapshot.group.id })
        ).first
        let snapshot = localGroup.map {
            remoteSnapshot.merged(with: SharedBudgetAreaSnapshot(group: $0))
        } ?? remoteSnapshot
        let group = try snapshot.apply(to: modelContext)
        guard await hydrateReceiptAssets(
            for: snapshot,
            group: group,
            modelContext: modelContext,
            database: container.sharedCloudDatabase,
            zoneID: recordID.zoneID
        ) else {
            throw SharedBudgetAreaError.receiptHydrationIncomplete
        }
        await retireOwnedAreaIfReplaced(groupID: group.id, newOwnerName: ownerName)
        defaults.removeObject(
            forKey: "elyraBudget.cloudKitSharedAreaSuppressed." + group.id.uuidString
        )
        defaults.set(true, forKey: sharedAreaKey(for: group.id))
        defaults.set(ownerName, forKey: sharedAreaOwnerKey(for: group.id))
        setLastSyncDate(record["updatedAt"] as? Date ?? .now, for: group.id)
        clearPendingShareDefaults()
        return group
    }

    private func clearPendingShareDefaults() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "elyraBudget.pendingCloudKitShare.recordName")
        defaults.removeObject(forKey: "elyraBudget.pendingCloudKitShare.zoneName")
        defaults.removeObject(forKey: "elyraBudget.pendingCloudKitShare.ownerName")
        defaults.removeObject(forKey: "elyraBudget.pendingCloudKitShare.failed")
    }

    /// Recovers shared areas when iOS did not deliver the share-accept callback
    /// to the app, for example after accepting an invitation from Settings.
    /// The shared database is the source of truth for invitations already
    /// accepted by the current iCloud account.
    func discoverAndImportSharedAreas(modelContext: ModelContext) async throws -> [BudgetGroup] {
        let database = container.sharedCloudDatabase
        let zones = try await retryingCloudKitOperation {
            try await database.allRecordZones()
        }
        var importedGroups: [BudgetGroup] = []

        for zone in zones where zone.zoneID.zoneName == zoneID.zoneName {
            let query = CKQuery(
                recordType: "SharedBudgetArea",
                predicate: NSPredicate(value: true)
            )
            let (matches, _) = try await retryingCloudKitOperation {
                try await database.records(
                    matching: query,
                    inZoneWith: zone.zoneID
                )
            }

            for (_, result) in matches {
                guard case .success(let record) = result else {
                    if case .failure(let error) = result {
                        AppLogger.persistence.error(
                            "CloudKit-Bereichsdatensatz konnte nicht gelesen werden: \(error.localizedDescription)"
                        )
                    }
                    continue
                }
                guard let data = record["payload"] as? Data else {
                    AppLogger.persistence.error(
                        "CloudKit-Bereichsdatensatz enthält kein gültiges Payload."
                    )
                    continue
                }

                let snapshot = try SharedBudgetAreaSnapshot.decode(data)
                let groupID = snapshot.group.id
                if UserDefaults.standard.bool(
                    forKey: "elyraBudget.cloudKitSharedAreaSuppressed." + groupID.uuidString
                ) {
                    continue
                }
                // After taking over an area, the previous owner's zone stays
                // visible until that person accepts the new invitation.
                if Self.isReplacedOwnerZone(ownerName: zone.zoneID.ownerName, for: groupID) {
                    continue
                }
                let existingGroup = try modelContext.fetch(
                    FetchDescriptor<BudgetGroup>(
                        predicate: #Predicate { $0.id == groupID }
                    )
                ).first
                if let existingGroup {
                    await retireOwnedAreaIfReplaced(
                        groupID: groupID,
                        newOwnerName: zone.zoneID.ownerName
                    )
                    UserDefaults.standard.set(true, forKey: sharedAreaKey(for: groupID))
                    UserDefaults.standard.set(
                        zone.zoneID.ownerName,
                        forKey: sharedAreaOwnerKey(for: groupID)
                    )
                    // Do not advance the sync cursor before the normal pull
                    // path has merged this remote snapshot. Otherwise the
                    // next pull sees an equal timestamp and skips the import.
                    // Known areas are not returned: callers switch the
                    // selection to returned groups, which must only happen
                    // for areas that were newly imported.
                    _ = existingGroup
                    continue
                }

                let group = try snapshot.apply(to: modelContext)
                guard await hydrateReceiptAssets(
                    for: snapshot,
                    group: group,
                    modelContext: modelContext,
                    database: database,
                    zoneID: zone.zoneID
                ) else {
                    throw SharedBudgetAreaError.receiptHydrationIncomplete
                }
                UserDefaults.standard.set(true, forKey: sharedAreaKey(for: group.id))
                UserDefaults.standard.set(
                    zone.zoneID.ownerName,
                    forKey: sharedAreaOwnerKey(for: group.id)
                )
                setLastSyncDate(record["updatedAt"] as? Date ?? .now, for: group.id)
                importedGroups.append(group)
            }
        }

        await markOwnedSharedAreasOnThisDevice(modelContext: modelContext)
        return importedGroups
    }

    /// The "shared" flag lives in UserDefaults and is therefore per device.
    /// A second device of the owner never ran `prepareShare`, so it would
    /// treat the area as private: deletions would create no tombstones and
    /// removing the area would leave the CloudKit record and share behind.
    /// Recover the flag from the owner's own zone. Data itself arrives through
    /// the normal SwiftData mirroring, so nothing is imported here.
    private func markOwnedSharedAreasOnThisDevice(modelContext: ModelContext) async {
        let database = container.privateCloudDatabase
        let query = CKQuery(recordType: "SharedBudgetArea", predicate: NSPredicate(value: true))
        let matches: [(CKRecord.ID, Result<CKRecord, Error>)]
        do {
            (matches, _) = try await retryingCloudKitOperation {
                try await database.records(matching: query, inZoneWith: zoneID)
            }
        } catch {
            // No zone yet means this account never shared anything.
            if let ckError = Self.underlyingCloudKitError(in: error),
               ckError.code == .zoneNotFound || ckError.code == .unknownItem {
                return
            }
            AppLogger.persistence.error(
                "Eigene geteilte Bereiche konnten nicht geprüft werden: \(error.localizedDescription)"
            )
            return
        }

        for (_, result) in matches {
            guard case .success(let record) = result,
                  let groupID = UUID(uuidString: record.recordID.recordName) else { continue }
            let defaults = UserDefaults.standard
            if defaults.bool(forKey: "elyraBudget.cloudKitSharedAreaSuppressed." + groupID.uuidString)
                || defaults.bool(forKey: "elyraBudget.cloudKitSharedAreaPendingDeletion." + groupID.uuidString)
                || Self.isShared(groupID: groupID) {
                continue
            }
            let exists = (try? modelContext.fetchCount(
                FetchDescriptor<BudgetGroup>(predicate: #Predicate { $0.id == groupID })
            )) ?? 0
            guard exists > 0 else { continue }
            defaults.set(true, forKey: sharedAreaKey(for: groupID))
            defaults.set(CKCurrentUserDefaultName, forKey: sharedAreaOwnerKey(for: groupID))
        }
    }

    func updateSharedArea(
        group: BudgetGroup
    ) async throws {
        guard UserDefaults.standard.bool(forKey: sharedAreaKey(for: group.id)) else { return }
        let (database, recordID) = databaseAndRecordID(for: group.id)
        let record = try await retryingCloudKitOperation {
            try await database.record(for: recordID)
        }
        Self.clearUnavailableFailureCount(for: group.id)
        try await upload(group: group, record: record, database: database)
    }

    /// While the owner's iCloud storage is full every upload fails. Retrying
    /// every 15 seconds only burns battery and quota requests, so uploads for
    /// that area pause for a while. Pulling continues, and the stored error
    /// keeps the failure visible to the user.
    private static let uploadSuspensionInterval: TimeInterval = 15 * 60
    private var uploadSuspensions: [UUID: (until: Date, error: Error)] = [:]
    private var appliedWhileSuspended: [UUID: String] = [:]

    private func throwIfUploadSuspended(for groupID: UUID) throws {
        guard let suspension = uploadSuspensions[groupID] else { return }
        if suspension.until > Date() {
            throw suspension.error
        }
        uploadSuspensions[groupID] = nil
    }

    private func suspendUploadsIfStorageFull(_ error: Error, groupID: UUID) {
        guard Self.underlyingCloudKitError(in: error)?.code == .quotaExceeded else { return }
        uploadSuspensions[groupID] = (
            Date().addingTimeInterval(Self.uploadSuspensionInterval),
            error
        )
    }

    /// Lets the user retry right away after freeing storage.
    func resumeUploads(for groupID: UUID) {
        uploadSuspensions[groupID] = nil
        appliedWhileSuspended[groupID] = nil
    }

    func pullSharedArea(
        group: BudgetGroup,
        modelContext: ModelContext
    ) async throws {
        guard UserDefaults.standard.bool(forKey: sharedAreaKey(for: group.id)) else { return }
        let (database, recordID) = databaseAndRecordID(for: group.id)

        // The sync loop runs every few seconds. Ask CloudKit for the small
        // `updatedAt` field only and skip the download of the whole payload
        // (up to ~900 KB) when neither side has changed.
        let probe = try await retryingCloudKitOperation {
            try await Self.probeRoot(recordID: recordID, in: database)
        }
        Self.clearUnavailableFailureCount(for: group.id)
        let storedChangeTag = changeTag(for: group.id)
        // Uploads are paused (owner's storage full) and nothing new arrived
        // since the last time remote changes were applied: skip the download.
        if uploadSuspensions[group.id].map({ $0.until > Date() }) == true,
           let probedTag = probe?.changeTag,
           appliedWhileSuspended[group.id] == probedTag {
            try throwIfUploadSuspended(for: group.id)
        }
        // The server's change tag is the authoritative signal that the record
        // changed. Comparing `updatedAt` against a local date depends on the
        // device clocks: a participant whose clock runs behind would write an
        // older `updatedAt` and their edits would be skipped as "not newer".
        if let probe,
           let probedUpdatedAt = probe.updatedAt,
           let probedTag = probe.changeTag,
           probedTag == storedChangeTag,
           latestLocalModification(for: group) <= probedUpdatedAt.addingTimeInterval(0.5),
           !hasPendingReceiptHydration(for: group) {
            return
        }

        let record = try await retryingCloudKitOperation {
            try await database.record(for: recordID)
        }
        let remoteUpdatedAt = record["updatedAt"] as? Date ?? .distantPast
        let lastSyncDate = lastSyncDate(for: group.id)
        let localModifiedAt = latestLocalModification(for: group)

        if localModifiedAt > remoteUpdatedAt.addingTimeInterval(0.5) {
            // Take over what the server already has before pushing. If the
            // upload fails (for example because the owner's iCloud storage is
            // full), incoming changes must still reach this device.
            if record.recordChangeTag != storedChangeTag,
               let data = record["payload"] as? Data,
               let remoteSnapshot = try? SharedBudgetAreaSnapshot.decode(data) {
                let merged = remoteSnapshot.merged(with: SharedBudgetAreaSnapshot(group: group))
                _ = try merged.apply(to: modelContext)
                _ = await hydrateReceiptAssets(
                    for: merged,
                    group: group,
                    modelContext: modelContext,
                    database: database,
                    zoneID: recordID.zoneID
                )
            }
            if uploadSuspensions[group.id].map({ $0.until > Date() }) == true {
                appliedWhileSuspended[group.id] = record.recordChangeTag
            }
            try throwIfUploadSuspended(for: group.id)
            try await upload(group: group, record: record, database: database)
            return
        }

        if let lastSyncDate,
           record.recordChangeTag == storedChangeTag,
           remoteUpdatedAt <= lastSyncDate.addingTimeInterval(0.5) {
            // Older app versions could persist the cursor before loading
            // receipt assets. Revisit the payload while a local transaction
            // still has a receipt reference but no bytes, so existing users
            // recover without needing a new remote edit.
            if hasPendingReceiptHydration(for: group),
               let data = record["payload"] as? Data {
                let snapshot = try SharedBudgetAreaSnapshot.decode(data)
                guard await hydrateReceiptAssets(
                    for: snapshot,
                    group: group,
                    modelContext: modelContext,
                    database: database,
                    zoneID: recordID.zoneID
                ) else {
                    throw SharedBudgetAreaError.receiptHydrationIncomplete
                }
            }
            return
        }

        guard let data = record["payload"] as? Data else {
            throw SharedBudgetAreaError.unsupportedPayload
        }
        let remoteSnapshot = try SharedBudgetAreaSnapshot.decode(data)
        let mergedSnapshot = remoteSnapshot.merged(with: SharedBudgetAreaSnapshot(group: group))
        _ = try mergedSnapshot.apply(to: modelContext)
        guard await hydrateReceiptAssets(
            for: mergedSnapshot,
            group: group,
            modelContext: modelContext,
            database: database,
            zoneID: recordID.zoneID
        ) else {
            throw SharedBudgetAreaError.receiptHydrationIncomplete
        }

        // If this device had records that were not part of the remote
        // snapshot, publish the merged result so both users converge on the
        // same complete set of records.
        if try mergedSnapshot.encodedData() != data {
            let mergedRecord = try await retryingCloudKitOperation {
                try await database.record(for: recordID)
            }
            try await upload(
                snapshot: mergedSnapshot,
                groupID: group.id,
                groupName: mergedSnapshot.group.name,
                record: mergedRecord,
                database: database,
                group: group
            )
        } else {
            setLastSyncDate(remoteUpdatedAt, for: group.id)
            setChangeTag(record.recordChangeTag, for: group.id)
        }
    }

    private func changeTagKey(for groupID: UUID) -> String {
        Self.changeTagKeyPrefix + groupID.uuidString
    }

    private func changeTag(for groupID: UUID) -> String? {
        UserDefaults.standard.string(forKey: changeTagKey(for: groupID))
    }

    private func setChangeTag(_ tag: String?, for groupID: UUID) {
        guard let tag else { return }
        UserDefaults.standard.set(tag, forKey: changeTagKey(for: groupID))
    }

    private func sharedAreaKey(for groupID: UUID) -> String {
        Self.sharedAreaPrefix + groupID.uuidString
    }

    private func sharedAreaOwnerKey(for groupID: UUID) -> String {
        sharedAreaOwnerPrefix + groupID.uuidString
    }

    private func sharedAreaLastSyncKey(for groupID: UUID) -> String {
        sharedAreaLastSyncPrefix + groupID.uuidString
    }

    private func lastSyncDate(for groupID: UUID) -> Date? {
        let value = UserDefaults.standard.double(forKey: sharedAreaLastSyncKey(for: groupID))
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    private func setLastSyncDate(_ date: Date, for groupID: UUID) {
        UserDefaults.standard.set(
            date.timeIntervalSince1970,
            forKey: sharedAreaLastSyncKey(for: groupID)
        )
    }

    private func latestLocalModification(for group: BudgetGroup) -> Date {
        var latest = group.updatedAt
        if let tombstoneDate = SharedBudgetAreaDeletionStore.load(for: group.id)
            .map(\.deletedAt)
            .max(), tombstoneDate > latest {
            latest = tombstoneDate
        }
        let dates = (group.monthlyAllocations ?? []).map(\.updatedAt)
            + (group.budgets ?? []).map(\.updatedAt)
            + (group.fixedCosts ?? []).map(\.updatedAt)
            + (group.savingsGoals ?? []).map(\.updatedAt)
            + (group.transactions ?? []).map(\.updatedAt)

        if let date = dates.max(), date > latest {
            latest = date
        }

        // Only `updatedAt` counts as a modification. `contribution.date` is
        // user data and may lie in the future, which would otherwise make the
        // local copy look newer than the server on every sync pass.
        for contribution in (group.savingsGoals ?? []).flatMap({ $0.contributions ?? [] })
        where contribution.updatedAt > latest {
            latest = contribution.updatedAt
        }
        return latest
    }

    private func hasPendingReceiptHydration(for group: BudgetGroup) -> Bool {
        (group.transactions ?? []).contains {
            $0.receiptRecordName != nil && $0.receiptData == nil
        }
    }

    private func upload(
        group: BudgetGroup,
        record: CKRecord,
        database: CKDatabase
    ) async throws {
        let localSnapshot = SharedBudgetAreaSnapshot(group: group)
        let mergedSnapshot: SharedBudgetAreaSnapshot
        if let remoteData = record["payload"] as? Data,
           let remoteSnapshot = try? SharedBudgetAreaSnapshot.decode(remoteData) {
            mergedSnapshot = remoteSnapshot.merged(with: localSnapshot)
        } else {
            mergedSnapshot = localSnapshot
        }
        try await upload(
            snapshot: mergedSnapshot,
            groupID: group.id,
            groupName: mergedSnapshot.group.name,
            record: record,
            database: database,
            group: group
        )
    }

    private func upload(
        snapshot: SharedBudgetAreaSnapshot,
        groupID: UUID,
        groupName: String,
        record: CKRecord,
        database: CKDatabase,
        group: BudgetGroup
    ) async throws {
        var candidate = record
        var candidateSnapshot = snapshot

        for attempt in 0..<5 {
            let syncDate = Date()
            candidate["name"] = groupName as CKRecordValue
            candidate["payload"] = try candidateSnapshot.encodedData() as CKRecordValue
            candidate["updatedAt"] = syncDate as CKRecordValue

            do {
                let (receiptRecords, receiptDigestUpdates) = try makeReceiptRecords(
                    for: group,
                    snapshot: candidateSnapshot,
                    root: candidate
                )
                defer { cleanupReceiptRecords(receiptRecords) }
                // Receipts first: they are immutable and idempotent. If they
                // fail, the root record is not touched and the whole upload is
                // retried. Writing the root first could leave a payload that
                // references receipts which never reached the server.
                try await retryingCloudKitOperation {
                    try await Self.saveReceiptRecordsChecked(receiptRecords, in: database)
                }
                storeReceiptDigests(receiptDigestUpdates, for: groupID)
                let savedRecords = try await retryingCloudKitOperation {
                    try await Self.saveRecordsChecked([candidate], in: database)
                }
                setChangeTag(savedRecords[candidate.recordID]?.recordChangeTag, for: groupID)
                try await cleanupRemovedReceiptAssetReferences(
                    for: candidateSnapshot,
                    group: group,
                    database: database,
                    zoneID: candidate.recordID.zoneID
                )
                setLastSyncDate(syncDate, for: groupID)
                return
            } catch let error as CKError where error.code == .serverRecordChanged && attempt < 4 {
                // Another device committed between our fetch and save. Merge
                // against Apple's current server record and retry with its
                // change tag instead of overwriting the other user's edit.
                guard let serverRecord = error.serverRecord
                    ?? error.userInfo[CKRecordChangedErrorServerRecordKey] as? CKRecord else {
                    throw error
                }
                if let remoteData = serverRecord["payload"] as? Data,
                   let remoteSnapshot = try? SharedBudgetAreaSnapshot.decode(remoteData) {
                    candidateSnapshot = remoteSnapshot.merged(with: candidateSnapshot)
                }
                candidate = serverRecord
            } catch {
                suspendUploadsIfStorageFull(error, groupID: groupID)
                throw error
            }
        }

        throw SharedBudgetAreaError.conflictRetryLimitExceeded
    }

    /// Builds receipt records for attachments the server does not have yet.
    /// A SHA-256 digest per receipt is remembered after a successful upload,
    /// so editing one transaction no longer re-uploads every receipt image.
    private func makeReceiptRecords(
        for group: BudgetGroup,
        snapshot: SharedBudgetAreaSnapshot,
        root: CKRecord
    ) throws -> (records: [CKRecord], digests: [String: String]) {
        let known = receiptDigests(for: group.id)
        let transactionsByID = Dictionary(
            (group.transactions ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var records: [CKRecord] = []
        var digests: [String: String] = [:]
        for item in snapshot.transactions {
            guard let receiptRecordName = item.receiptRecordName,
                  let transaction = transactionsByID[item.id],
                  let receiptData = transaction.receiptData else { continue }

            let digest = SHA256.hash(data: receiptData)
                .map { String(format: "%02x", $0) }
                .joined()
            if known[receiptRecordName] == digest { continue }

            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("elyra-receipt-\(item.id.uuidString)")
            try receiptData.write(to: url, options: .atomic)
            let record = CKRecord(
                recordType: "SharedBudgetReceipt",
                recordID: CKRecord.ID(recordName: receiptRecordName, zoneID: root.recordID.zoneID)
            )
            record.parent = CKRecord.Reference(record: root, action: .deleteSelf)
            record["transactionID"] = item.id.uuidString as CKRecordValue
            record["asset"] = CKAsset(fileURL: url)
            records.append(record)
            digests[receiptRecordName] = digest
        }
        return (records, digests)
    }

    private func receiptDigestsKey(for groupID: UUID) -> String {
        "elyraBudget.cloudKitReceiptDigests." + groupID.uuidString
    }

    private func receiptDigests(for groupID: UUID) -> [String: String] {
        UserDefaults.standard.dictionary(forKey: receiptDigestsKey(for: groupID)) as? [String: String] ?? [:]
    }

    private func storeReceiptDigests(_ digests: [String: String], for groupID: UUID) {
        guard !digests.isEmpty else { return }
        var all = receiptDigests(for: groupID)
        all.merge(digests) { _, new in new }
        UserDefaults.standard.set(all, forKey: receiptDigestsKey(for: groupID))
    }

    private func forgetReceiptDigest(_ recordName: String, for groupID: UUID) {
        var all = receiptDigests(for: groupID)
        guard all.removeValue(forKey: recordName) != nil else { return }
        UserDefaults.standard.set(all, forKey: receiptDigestsKey(for: groupID))
    }

    private func hydrateReceiptAssets(
        for snapshot: SharedBudgetAreaSnapshot,
        group: BudgetGroup,
        modelContext: ModelContext,
        database: CKDatabase,
        zoneID: CKRecordZone.ID
    ) async -> Bool {
        var didChange = false
        var didFail = false
        for item in snapshot.transactions {
            guard item.receiptRecordName != nil,
                  let transaction = (group.transactions ?? []).first(where: { $0.id == item.id }) else { continue }
            let recordID = CKRecord.ID(
                recordName: item.receiptRecordName!,
                zoneID: zoneID
            )
            do {
                let record = try await retryingCloudKitOperation {
                    try await database.record(for: recordID)
                }
                guard let asset = record["asset"] as? CKAsset,
                      let fileURL = asset.fileURL,
                      let data = try? Data(contentsOf: fileURL) else {
                    didFail = true
                    continue
                }
                transaction.receiptData = data
                didChange = true
            } catch let error as CKError where error.code == .unknownItem {
                // The payload can outlive an asset during a cleanup race or
                // after an older installation already removed the record.
                // Keep the stable reference so another device can recreate
                // the asset, but do not block the complete shared-area sync.
                forgetReceiptDigest(item.receiptRecordName!, for: group.id)
                AppLogger.persistence.error(
                    "CloudKit-Beleg-Record fehlt weiterhin: \(error.localizedDescription)"
                )
            } catch {
                didFail = true
                AppLogger.persistence.error(
                    "CloudKit-Beleg konnte nicht geladen werden: \(error.localizedDescription)"
                )
            }
        }
        if didChange {
            do {
                try modelContext.save()
            } catch {
                modelContext.rollback()
                AppLogger.persistence.error(
                    "Receipt-Daten konnten nach der CloudKit-Hydration nicht gespeichert werden: \(error.localizedDescription)"
                )
                return false
            }
        }
        return !didFail
    }

    /// Receipt records are children of the shared root and are therefore
    /// deleted automatically with it. When only the receipt is removed, the
    /// payload no longer references its deterministic child record. Delete
    /// those records only in the owner's private zone; participants must never
    /// attempt to mutate the shared zone.
    private func cleanupRemovedReceiptAssetReferences(
        for snapshot: SharedBudgetAreaSnapshot,
        group: BudgetGroup,
        database: CKDatabase,
        zoneID: CKRecordZone.ID
    ) async throws {
        guard zoneID.ownerName == CKCurrentUserDefaultName else { return }

        let deletedTransactionIDs = Set(
            (snapshot.tombstones ?? [])
                .filter { $0.kind == .transaction }
                .compactMap { UUID(uuidString: $0.key) }
        )
        let tombstonedReceiptIDs = deletedTransactionIDs.map {
            CKRecord.ID(
                recordName: "receipt-\($0.uuidString)",
                zoneID: zoneID
            )
        }
        let removedReceiptIDs = (group.transactions ?? [])
            .filter { transaction in
                !deletedTransactionIDs.contains(transaction.id)
                    && snapshot.transactions.first(where: { $0.id == transaction.id })?.receiptRecordName == nil
                    && transaction.receiptData == nil
                    && transaction.receiptFilename == nil
            }
            .map {
                CKRecord.ID(
                    recordName: "receipt-\($0.id.uuidString)",
                    zoneID: zoneID
                )
            }
        let deletedReceiptIDs = Array(
            Set(tombstonedReceiptIDs + removedReceiptIDs)
        )

        guard !deletedReceiptIDs.isEmpty else { return }
        var existingIDs: [CKRecord.ID] = []
        for recordID in deletedReceiptIDs {
            do {
                _ = try await database.record(for: recordID)
                existingIDs.append(recordID)
            } catch let error as CKError where error.code == .unknownItem {
                continue
            }
        }
        guard !existingIDs.isEmpty else { return }
        try await retryingCloudKitOperation {
            try await Self.deleteRecordsChecked(existingIDs, in: database)
        }
    }

    private func cleanupReceiptRecords(_ records: [CKRecord]) {
        for record in records {
            guard let asset = record["asset"] as? CKAsset, let fileURL = asset.fileURL else { continue }
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    private func databaseAndRecordID(for groupID: UUID) -> (CKDatabase, CKRecord.ID) {
        let ownerName = UserDefaults.standard.string(
            forKey: sharedAreaOwnerKey(for: groupID)
        ) ?? CKCurrentUserDefaultName
        let recordZoneID = CKRecordZone.ID(
            zoneName: zoneID.zoneName,
            ownerName: ownerName
        )
        let database: CKDatabase = ownerName == CKCurrentUserDefaultName
            ? container.privateCloudDatabase
            : container.sharedCloudDatabase
        return (
            database,
            CKRecord.ID(recordName: groupID.uuidString, zoneID: recordZoneID)
        )
    }

    private func fetchSharedRecord(recordID: CKRecord.ID) async throws -> CKRecord {
        try await retryingCloudKitOperation {
            try await container.sharedCloudDatabase.record(for: recordID)
        }
    }

    private func retryingCloudKitOperation<T>(
        _ operation: () async throws -> T
    ) async throws -> T {
        let maximumAttempts = 5
        var attempt = 0

        while true {
            do {
                return try await operation()
            } catch let error as CKError
                where Self.isRetryableCloudKitError(error) && attempt < maximumAttempts - 1 {
                attempt += 1
                let delay = error.retryAfterSeconds ?? Double(attempt)
                try await Task.sleep(for: .seconds(max(1, delay)))
            }
        }
    }

    /// `CKDatabase.modifyRecords` only throws for operation-level failures.
    /// Per-record failures (for example `.quotaExceeded` or
    /// `.serverRecordChanged`) are returned in `saveResults`, so they must be
    /// inspected explicitly. Otherwise a full iCloud storage is swallowed and
    /// the app wrongly records the upload as successful.
    @discardableResult
    private static func saveRecordsChecked(
        _ records: [CKRecord],
        in database: CKDatabase,
        savePolicy: CKModifyRecordsOperation.RecordSavePolicy = .ifServerRecordUnchanged
    ) async throws -> [CKRecord.ID: CKRecord] {
        guard !records.isEmpty else { return [:] }
        let result = try await database.modifyRecords(
            saving: records,
            deleting: [],
            savePolicy: savePolicy
        )
        var failures: [CKError] = []
        var saved: [CKRecord.ID: CKRecord] = [:]
        for (recordID, saveResult) in result.saveResults {
            switch saveResult {
            case .success(let record):
                saved[recordID] = record
            case .failure(let error):
                failures.append((error as? CKError) ?? CKError(.internalError))
            }
        }
        guard !failures.isEmpty else { return saved }
        // Sibling records of an atomic batch report `.batchRequestFailed`;
        // surface the record that actually caused the failure.
        let meaningful = failures.filter { $0.code != .batchRequestFailed }
        let preferred = meaningful.first(where: { $0.code == .quotaExceeded })
            ?? meaningful.first(where: { $0.code == .serverRecordChanged })
            ?? meaningful.first
            ?? failures[0]
        throw preferred
    }
    /// Fetches only the `updatedAt` key plus the server-assigned change tag of
    /// the shared-area root record.
    private static func probeRoot(
        recordID: CKRecord.ID,
        in database: CKDatabase
    ) async throws -> (updatedAt: Date?, changeTag: String?)? {
        let results = try await database.records(for: [recordID], desiredKeys: ["updatedAt"])
        guard let result = results[recordID] else { return nil }
        let record = try result.get()
        return (record["updatedAt"] as? Date, record.recordChangeTag)
    }

    /// Deletes records and surfaces per-record failures. A record that is
    /// already gone (`.unknownItem`) counts as deleted.
    private static func deleteRecordsChecked(
        _ recordIDs: [CKRecord.ID],
        in database: CKDatabase
    ) async throws {
        guard !recordIDs.isEmpty else { return }
        let result = try await database.modifyRecords(saving: [], deleting: recordIDs)
        var failures: [CKError] = []
        for (_, deleteResult) in result.deleteResults {
            if case .failure(let error) = deleteResult {
                let ckError = (error as? CKError) ?? CKError(.internalError)
                if ckError.code != .unknownItem { failures.append(ckError) }
            }
        }
        let meaningful = failures.filter { $0.code != .batchRequestFailed }
        if let failure = meaningful.first ?? failures.first { throw failure }
    }

    /// Receipt records are immutable and re-created on every upload. Saving
    /// them with `.allKeys` avoids a bogus `.serverRecordChanged` conflict for
    /// receipts that already exist on the server.
    private static func saveReceiptRecordsChecked(
        _ records: [CKRecord],
        in database: CKDatabase
    ) async throws {
        _ = try await saveRecordsChecked(records, in: database, savePolicy: .allKeys)
    }
}

extension Notification.Name {
    static let elyraBudgetCloudKitShareAccepted = Notification.Name(
        "elyraBudget.cloudKitShareAccepted"
    )
    /// Posted when CloudKit reports a change in a shared budget area.
    static let elyraSharedAreaRemoteChange = Notification.Name(
        "elyraBudget.sharedAreaRemoteChange"
    )
}
