import Foundation

/// The fields of an editor at one moment. An editor has unsaved changes when
/// they differ from those it opened with.
struct EditorValues: Equatable {
    private let fields: [AnyHashable]

    /// Spaces around a text are not saved, and an empty amount is as good as
    /// zero: neither counts as a change.
    init(_ fields: [(any Hashable)?]) {
        self.fields = fields.map { field -> AnyHashable in
            switch field {
            case let text as String:
                AnyHashable(text.trimmingCharacters(in: .whitespacesAndNewlines))
            case let amount as Decimal where amount == 0:
                AnyHashable("")
            case let value?:
                AnyHashable(value)
            case nil:
                AnyHashable("")
            }
        }
    }
}
