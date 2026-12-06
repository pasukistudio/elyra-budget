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

/// Stays in the schema so existing stores keep opening unchanged. Nothing
/// writes or reads these records any more.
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
