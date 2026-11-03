import CloudKit
import Foundation
import SwiftData

enum SharedBudgetAreaRecordKind: String, Codable {
    case allocation
    case budget
    case transaction
    case fixedCost
    case savingsGoal
    case contribution
}

@Model
final class SharedBudgetAreaTombstoneRecord {
    var id: UUID = UUID()
    var groupID: UUID = UUID()
    var key: String = ""
    var kindRawValue: String = SharedBudgetAreaRecordKind.transaction.rawValue
    var deletedAt: Date = Date()

    init(groupID: UUID, key: String, kind: SharedBudgetAreaRecordKind, deletedAt: Date) {
        self.id = UUID()
        self.groupID = groupID
        self.key = key
        self.kindRawValue = kind.rawValue
        self.deletedAt = deletedAt
    }
}

struct SharedBudgetAreaTombstone: Codable, Hashable {
    let key: String
    let kind: SharedBudgetAreaRecordKind
    let deletedAt: Date
}

enum SharedBudgetAreaDeletionStore {
    private static let prefix = "elyraBudget.cloudKitSharedAreaTombstones."

    static func record(_ tombstone: SharedBudgetAreaTombstone, for groupID: UUID) {
        var tombstones = load(for: groupID)
        if let index = tombstones.firstIndex(where: { $0.key == tombstone.key && $0.kind == tombstone.kind }) {
            guard tombstones[index].deletedAt <= tombstone.deletedAt else { return }
            tombstones[index] = tombstone
        } else {
            tombstones.append(tombstone)
        }
        if let data = try? JSONEncoder().encode(tombstones) {
            UserDefaults.standard.set(data, forKey: prefix + groupID.uuidString)
        }
    }

    static func load(for groupID: UUID) -> [SharedBudgetAreaTombstone] {
        guard let data = UserDefaults.standard.data(forKey: prefix + groupID.uuidString),
              let tombstones = try? JSONDecoder().decode([SharedBudgetAreaTombstone].self, from: data) else {
            return []
        }
        return tombstones
    }

    static func latestDate(for groupID: UUID) -> Date? {
        load(for: groupID).map(\.deletedAt).max()
    }

    static func remove(for groupID: UUID) {
        UserDefaults.standard.removeObject(forKey: prefix + groupID.uuidString)
    }
}
