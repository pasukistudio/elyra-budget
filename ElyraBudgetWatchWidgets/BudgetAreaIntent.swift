import AppIntents
import WidgetKit

/// Welchen Bereich eine Komplikation zeigt. Ohne Wahl den ersten.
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
    /// eingespielt). Angezeigt wird dann der erste Bereich.
    func entities(for identifiers: [UUID]) async throws -> [BudgetAreaEntity] {
        let known = Self.areas()
        let stored = WatchSharedStore().load()?.areas ?? []
        return identifiers.map { id in
            // The ID chosen for the complication may be a former one.
            stored.first { $0.matches(id) }.map { BudgetAreaEntity(id: id, name: $0.name) }
                ?? BudgetAreaEntity(id: id, name: known.first?.name ?? String(localized: "Rest im Monat"))
        }
    }

    func suggestedEntities() async throws -> [BudgetAreaEntity] {
        Self.areas()
    }
}
