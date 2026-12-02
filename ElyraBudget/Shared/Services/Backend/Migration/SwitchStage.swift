#if ACCOUNT
import Foundation

/// Where the switch from iCloud to the account stands, see
/// `supabase/design/umstellung-nutzer.md`.
enum SwitchStage: String, CaseIterable, Identifiable {
    case off
    case announcement
    case transition
    case completion

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Aus"
        case .announcement: return "A: Ankündigung"
        case .transition: return "B: Übergang"
        case .completion: return "C: Abschluss"
        }
    }

    var offersAssistant: Bool { self == .transition || self == .completion }

    static let overrideKey = "elyraBudget.debug.migrationStage"
    static let completedKey = "elyraBudget.migration.completed"
    static let introSeenKey = "elyraBudget.migration.introSeen"
    static let reminderSeenKey = "elyraBudget.migration.reminderSeen"

    /// Two weeks after version 1.6.0 is released. Move it if the release
    /// date changes.
    static let releaseDeadline: Date? = {
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 23
        return Calendar(identifier: .gregorian).date(from: parts)
    }()

    /// Debug builds start without a switch and pick one in the developer
    /// settings; every other build is in the transition.
    static var standard: SwitchStage {
        #if DEBUG
        .off
        #else
        .transition
        #endif
    }

    static func current(_ defaults: UserDefaults = .standard) -> SwitchStage {
        defaults.string(forKey: overrideKey).flatMap(SwitchStage.init(rawValue:)) ?? standard
    }

    static var isCompleted: Bool { UserDefaults.standard.bool(forKey: completedKey) }

    /// Set once and never taken back: whoever has switched does not return to
    /// iCloud by signing out or deleting the account.
    static let iCloudEndedKey = "elyraBudget.migration.iCloudEnded"

    static func isICloudEnded(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: iCloudEndedKey) || defaults.bool(forKey: completedKey)
    }

    static func markCompleted(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: iCloudEndedKey)
        defaults.set(true, forKey: completedKey)
        // Tests use their own defaults and must not leave a note behind.
        if defaults === UserDefaults.standard {
            SwitchMarker.keychain.set()
        }
    }

    /// The account is gone, so the assistant is offered again.
    static func forgetAccount(_ defaults: UserDefaults = .standard) {
        // Switches made before the second key existed.
        if defaults.bool(forKey: completedKey) {
            defaults.set(true, forKey: iCloudEndedKey)
        }
        defaults.set(false, forKey: completedKey)
    }

    /// Whether to show the full page: once at the start, and once more shortly
    /// before the transition ends.
    func page(
        completed: Bool,
        introSeen: Bool,
        reminderSeen: Bool,
        deadline: Date?,
        now: Date = .now
    ) -> SwitchPage? {
        guard self != .off, !completed else { return nil }
        if !introSeen { return .intro }
        if self == .transition, !reminderSeen, let deadline,
           deadline.timeIntervalSince(now) <= 2 * 24 * 60 * 60 {
            return .reminder
        }
        return nil
    }
}

enum SwitchPage: String, Identifiable {
    case intro
    case reminder

    var id: String { rawValue }
}
#endif
