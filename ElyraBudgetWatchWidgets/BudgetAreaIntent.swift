import AppIntents
import WidgetKit

/// Welchen Bereich die Komplikation „Fester Bereich" zeigt. Ohne Wahl folgt
/// sie der Uhr-App.
struct BudgetAreaIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Bereich"
    static let isDiscoverable = false

    @Parameter(title: "Bereich")
    var area: BudgetAreaEntity?

    init() {}

    init(area: BudgetAreaEntity) {
        self.area = area
    }
}

nonisolated struct BudgetAreaEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Bereich"
    static let defaultQuery = BudgetAreaQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

/// Die Bereiche aus dem letzten Stand, den die Uhr-App gespeichert hat.
nonisolated struct BudgetAreaQuery: EntityQuery {
    static func areas() -> [BudgetAreaEntity] {
        (WatchSharedStore().load()?.areas ?? []).map { BudgetAreaEntity(id: $0.id, name: $0.name) }
    }

    /// Eine unbekannte ID bleibt erhalten (Pro pausiert, Sicherung noch nicht
    /// eingespielt). Angezeigt wird dann der Bereich der Uhr-App.
    func entities(for identifiers: [UUID]) async throws -> [BudgetAreaEntity] {
        let known = Self.areas()
        return identifiers.map { id in
            known.first { $0.id == id } ?? BudgetAreaEntity(id: id, name: "Wie in der Uhr-App")
        }
    }

    func suggestedEntities() async throws -> [BudgetAreaEntity] {
        Self.areas()
    }
}
