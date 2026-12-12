import Foundation

/// The budget the last new booking of an area went to, to propose it again.
/// Kept on this device only.
struct LastUsedBudget {
    static let keyPrefix = "elyraBudget.lastBudget."

    var defaults: UserDefaults = .standard

    /// The proposal for a new booking: the last one, if it is still one of the
    /// area's budgets.
    func budget(in group: BudgetGroup?, from budgets: [Budget]) -> Budget? {
        guard let group,
              let id = defaults.string(forKey: key(group)) else { return nil }
        return budgets.first { $0.group === group && !$0.isArchived && $0.id.uuidString == id }
    }

    /// "No budget" is remembered too: then nothing is proposed.
    func remember(_ budget: Budget?, in group: BudgetGroup?) {
        guard let group else { return }
        if let budget {
            defaults.set(budget.id.uuidString, forKey: key(group))
        } else {
            defaults.removeObject(forKey: key(group))
        }
    }

    private func key(_ group: BudgetGroup) -> String {
        Self.keyPrefix + group.id.uuidString
    }
}
