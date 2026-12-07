import Foundation

extension FixedCost {
    /// By name. The creation time is no fixed order: a backup keeps it only
    /// to the second, so entries made together come back in any order.
    static func inDisplayOrder(_ costs: [FixedCost]) -> [FixedCost] {
        costs.sorted { first, second in
            switch first.title.localizedStandardCompare(second.title) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: first.id.uuidString < second.id.uuidString
            }
        }
    }
}
