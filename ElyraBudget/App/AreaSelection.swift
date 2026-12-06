import Foundation
import SwiftData

/// Which area the main screen shows.
enum AreaSelection {
    /// The area to show. The selected one stays while it is still one of the
    /// areas. Otherwise the saved ID is looked up, because a restored backup
    /// brings every area back as a new object with the same ID. Without that,
    /// the screen keeps an object that no longer exists and shows an empty area.
    static func resolve(
        selected: BudgetGroup?,
        among groups: [BudgetGroup],
        persistedID: String
    ) -> BudgetGroup? {
        if let selected, groups.contains(where: { $0.persistentModelID == selected.persistentModelID }) {
            return selected
        }
        if !persistedID.isEmpty,
           let saved = groups.first(where: { $0.id.uuidString == persistedID }) {
            return saved
        }
        return groups.first
    }
}
