import Foundation

/// Areas and budgets that got a new ID on this device (first sign-in, copy
/// into another account). The watch still knows the old one: an expense that
/// waited there, and its choice of area, follow to the new ID.
nonisolated struct RenamedIDs {
    static let key = "elyraBudget.renamedIDs"
    static var standard: RenamedIDs { RenamedIDs(defaults: .standard) }

    let defaults: UserDefaults

    /// Old ID to the one that replaced it.
    private var stored: [String: String] {
        defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func record(_ map: [UUID: UUID]) {
        var result = stored
        for (old, new) in map where old != new {
            // The new ID is the current one, also if it was replaced before
            // (back to an earlier account).
            result[new.uuidString] = nil
            result[old.uuidString] = new.uuidString
        }
        defaults.set(result, forKey: Self.key)
    }

    /// The ID `id` goes by now.
    func current(_ id: UUID) -> UUID {
        let map = stored
        var result = id.uuidString
        var seen: Set<String> = [result]
        while let next = map[result], seen.insert(next).inserted { result = next }
        return UUID(uuidString: result) ?? id
    }

    /// The IDs `id` went by before.
    func former(of id: UUID) -> [UUID] {
        stored.keys.compactMap(UUID.init)
            .filter { $0 != id && current($0) == id }
            .sorted { $0.uuidString < $1.uuidString }
    }
}
