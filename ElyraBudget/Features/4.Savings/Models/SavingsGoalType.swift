import Foundation

enum SavingsGoalType: String, CaseIterable, Identifiable {
    case goal
    case reserve

    var id: String { rawValue }

    var title: String {
        switch self {
        case .goal: String(localized: "Sparziel")
        case .reserve: String(localized: "Freie Rücklage")
        }
    }

    var creationTitle: String {
        switch self {
        case .goal: String(localized: "Sparziel")
        case .reserve: String(localized: "Rücklage")
        }
    }

    var editTitle: String {
        switch self {
        case .goal: String(localized: "Sparziel")
        case .reserve: String(localized: "Rücklage")
        }
    }
}
