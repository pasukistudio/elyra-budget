import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

// Checks the assumptions the planned sync makes about SwiftData's history.

@Model
final class HistoryParent {
    @Attribute(.preserveValueOnDeletion) var id: UUID = UUID()
    var name: String = ""
    @Relationship(deleteRule: .cascade, inverse: \HistoryChild.owner)
    var owned: [HistoryChild]? = []
    @Relationship(deleteRule: .nullify, inverse: \HistoryChild.link)
    var linked: [HistoryChild]? = []

    init(name: String) { self.name = name }
}

@Model
final class HistoryChild {
    @Attribute(.preserveValueOnDeletion) var id: UUID = UUID()
    var owner: HistoryParent?
    var link: HistoryParent?

    init() {}
}

// The same entity before and after marking `id`, as an existing store sees it.
enum HistoryStoreBefore {
    @Model
    final class Item {
        var id: UUID = UUID()
        var name: String = ""
        init(name: String) { self.name = name }
    }
}

enum HistoryStoreAfter {
    @Model
    final class Item {
        @Attribute(.preserveValueOnDeletion) var id: UUID = UUID()
        var name: String = ""
        init(name: String) { self.name = name }
    }
}

private struct HistorySummary {
    var inserted: [String] = []
    var updated: [String] = []
    var deletedIDs: [UUID] = []
    var deletionsWithoutID = 0
    var authors: Set<String> = []
}

@MainActor
extension ElyraBudgetTests {
    private func temporaryStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("history-\(UUID().uuidString).store")
    }

    private func historyContainer(
        url: URL,
        cloudKit: ModelConfiguration.CloudKitDatabase = .none
    ) throws -> ModelContainer {
        let schema = Schema([HistoryParent.self, HistoryChild.self])
        return try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: cloudKit)]
        )
    }

    private func summary(
        of context: ModelContext,
        after token: DefaultHistoryToken? = nil
    ) throws -> (HistorySummary, DefaultHistoryToken?) {
        var descriptor = HistoryDescriptor<DefaultHistoryTransaction>()
        if let token {
            descriptor.predicate = #Predicate { $0.token > token }
        }
        var result = HistorySummary()
        var last = token
        for transaction in try context.fetchHistory(descriptor) {
            if let author = transaction.author { result.authors.insert(author) }
            last = transaction.token
            for change in transaction.changes {
                switch change {
                case .insert(let insert):
                    result.inserted.append(insert.changedPersistentIdentifier.entityName)
                case .update(let update):
                    result.updated.append(update.changedPersistentIdentifier.entityName)
                case .delete(let delete):
                    if let parent = delete as? DefaultHistoryDelete<HistoryParent>,
                       let id = parent.tombstone[\.id] as? UUID {
                        result.deletedIDs.append(id)
                    } else if let child = delete as? DefaultHistoryDelete<HistoryChild>,
                              let id = child.tombstone[\.id] as? UUID {
                        result.deletedIDs.append(id)
                    } else {
                        result.deletionsWithoutID += 1
                    }
                @unknown default:
                    break
                }
            }
        }
        return (result, last)
    }

    @Test func historyReportsWritesCascadesAndDeletedIDs() throws {
        let container = try historyContainer(url: temporaryStoreURL())
        let context = ModelContext(container)
        context.author = "app"
        let parent = HistoryParent(name: "A")
        let other = HistoryParent(name: "B")
        let owned = HistoryChild()
        let linked = HistoryChild()
        context.insert(parent)
        context.insert(other)
        context.insert(owned)
        context.insert(linked)
        owned.owner = parent
        linked.link = parent
        try context.save()
        let (initial, mark) = try summary(of: context)
        #expect(initial.inserted.count == 4)
        #expect(initial.authors == ["app"])

        let expected: Set<UUID> = [parent.id, owned.id]
        context.delete(parent)
        try context.save()

        let (afterDelete, _) = try summary(of: context, after: mark)
        #expect(Set(afterDelete.deletedIDs) == expected, "deleted: \(afterDelete)")
        #expect(afterDelete.deletionsWithoutID == 0)
        #expect(afterDelete.updated.contains("HistoryChild"), "nullify: \(afterDelete)")
    }

    @Test func historySeparatesAuthorsAndContinuesAfterToken() throws {
        let container = try historyContainer(url: temporaryStoreURL())
        let local = ModelContext(container)
        local.author = "app"
        let parent = HistoryParent(name: "A")
        local.insert(parent)
        try local.save()
        let (_, mark) = try summary(of: local)

        let server = ModelContext(container)
        server.author = "sync"
        server.insert(HistoryParent(name: "vom Server"))
        try server.save()

        let (later, _) = try summary(of: local, after: mark)
        #expect(later.authors == ["sync"], "later: \(later)")
        #expect(later.inserted.count == 1)
    }

    @Test func historyWorksWithCloudKitMirroredStore() throws {
        let container = try historyContainer(
            url: temporaryStoreURL(),
            cloudKit: .private("iCloud.de.pasukistudio.elyrabudget")
        )
        let context = ModelContext(container)
        context.author = "app"
        let parent = HistoryParent(name: "A")
        context.insert(parent)
        try context.save()
        let id = parent.id
        context.delete(parent)
        try context.save()

        let (result, _) = try summary(of: context)
        #expect(result.inserted.contains("HistoryParent"), "\(result)")
        #expect(result.deletedIDs == [id], "\(result)")
    }

    @Test func markingIDKeepsExistingStoreAndOlderRecords() throws {
        let url = temporaryStoreURL()
        let originalID: UUID = try {
            let schema = Schema([HistoryStoreBefore.Item.self])
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
            )
            let context = ModelContext(container)
            let item = HistoryStoreBefore.Item(name: "bestehend")
            context.insert(item)
            try context.save()
            return item.id
        }()

        let schema = Schema([HistoryStoreAfter.Item.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
        )
        let context = ModelContext(container)
        let items = try context.fetch(FetchDescriptor<HistoryStoreAfter.Item>())
        #expect(items.map(\.name) == ["bestehend"])
        #expect(items.map(\.id) == [originalID])

        let item = try #require(items.first)
        context.delete(item)
        try context.save()

        let deletedIDs = try context.fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>())
            .flatMap(\.changes)
            .compactMap { change -> UUID? in
                guard case .delete(let delete) = change,
                      let typed = delete as? DefaultHistoryDelete<HistoryStoreAfter.Item> else { return nil }
                return typed.tombstone[\.id] as? UUID
            }
        #expect(deletedIDs == [originalID])
    }
}
