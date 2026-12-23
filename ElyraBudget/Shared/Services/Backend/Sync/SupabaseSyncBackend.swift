import Foundation
import Supabase

/// The sync backend against the Supabase project.
@MainActor
struct SupabaseSyncBackend: SyncBackend {
    private let client = BackendClient.shared
    private let pageSize = 1_000

    func householdIDs() async throws -> [UUID] {
        let user = try await client.auth.session.user.id
        let rows: [SyncRow] = try await client.from("household_members")
            .select("household_id")
            .eq("user_id", value: SyncFormat.key(user))
            .execute()
            .value
        return rows.compactMap { $0.uuid("household_id") }
    }

    func sharedHouseholdIDs() async throws -> Set<UUID> {
        // The access rules show the members of one's own areas only.
        var rows: [SyncRow] = []
        while true {
            let page: [SyncRow] = try await client.from("household_members")
                .select("household_id, user_id")
                .order("household_id")
                .order("user_id")
                .range(from: rows.count, to: rows.count + pageSize - 1)
                .execute()
                .value
            rows += page
            if page.count < pageSize { break }
        }
        let members = Dictionary(grouping: rows.compactMap { $0.uuid("household_id") }) { $0 }
        return Set(members.filter { $0.value.count > 1 }.keys)
    }

    func sequence(of household: UUID) async throws -> Int {
        do {
            return try await client
                .rpc("household_seq", params: ["household": SyncFormat.key(household)])
                .execute()
                .value
        } catch let error as PostgrestError where Self.refuses(error) {
            throw SyncError.accessRefused(error.message)
        }
    }

    func sharingStatus(of household: UUID) async throws -> SharingStatus? {
        try await SharingStatus.fetch(household)
    }

    static func refuses(_ error: PostgrestError) -> Bool {
        error.code == "42501"
    }

    func rows(_ table: SyncTable, household: UUID, after: Int, upTo: Int) async throws -> [SyncRow] {
        try await Self.allRows(after: after, pageSize: pageSize) { last in
            do {
                return try await client.from(table.rawValue)
                    .select()
                    .eq(table.householdColumn, value: SyncFormat.key(household))
                    .gt("change_seq", value: last)
                    .lte("change_seq", value: upTo)
                    .order("change_seq")
                    .limit(pageSize)
                    .execute()
                    .value
            } catch let error as PostgrestError where Self.lacksTable(error) {
                throw SyncError.tableMissing
            }
        }
    }

    /// Collects the pages of rows sorted by `change_seq`. Each page starts after
    /// the last number of the one before, not at a position: a row changed
    /// meanwhile gets a new number and leaves the range, and with positions the
    /// rows behind it would move up and one be skipped. The number is unique
    /// within an area.
    static func allRows(
        after: Int,
        pageSize: Int,
        page: (_ after: Int) async throws -> [SyncRow]
    ) async throws -> [SyncRow] {
        var result: [SyncRow] = []
        var last = after
        while true {
            let rows = try await page(last)
            result += rows
            guard rows.count >= pageSize, let next = rows.last?.int("change_seq"), next > last else { return result }
            last = next
        }
    }

    func createHousehold(_ row: SyncRow) async throws {
        // A plain insert: the membership only exists after the database
        // trigger ran, so the new row cannot be returned yet.
        do {
            do {
                try await client.from(SyncTable.households.rawValue)
                    .insert(row, returning: .minimal)
                    .execute()
            } catch let error as PostgrestError where Self.lacksColumn(SyncMapping.currencyColumn, error) {
                // A server without the currency column: the area is made without it.
                var withoutCurrency = row
                withoutCurrency[SyncMapping.currencyColumn] = nil
                try await client.from(SyncTable.households.rawValue)
                    .insert(withoutCurrency, returning: .minimal)
                    .execute()
            }
        } catch let error as PostgrestError where error.code == "23505" {
            // Duplicate key: someone else, for example another member of this
            // area, already created it.
            throw SyncError.householdBelongsToSomeoneElse
        }
    }

    func upsert(_ rows: [SyncRow], into table: SyncTable) async throws {
        do {
            try await client.from(table.rawValue)
                .upsert(rows, returning: .minimal)
                .execute()
        } catch let error as PostgrestError where Self.lacksTable(error) {
            throw SyncError.tableMissing
        } catch let error as PostgrestError where Self.refuses(error) {
            throw SyncError.accessRefused(error.message)
        } catch let error as PostgrestError
            where table == .budgets && Self.lacksColumn(SyncMapping.hiddenColumn, error) {
            // The server does not keep deleted budgets yet; the rest still goes.
            try await upsert(rows.map { row in
                var row = row
                row[SyncMapping.hiddenColumn] = nil
                return row
            }, into: table)
        } catch let error as PostgrestError
            where table == .budgets && Self.lacksColumn(SyncMapping.pausedPeriodsColumn, error) {
            // The server does not keep restart gaps yet; the rest still goes.
            try await upsert(rows.map { row in
                var row = row
                row[SyncMapping.pausedPeriodsColumn] = nil
                return row
            }, into: table)
        } catch let error as PostgrestError
            where table == .budgets && Self.lacksColumn(SyncMapping.archiveDateColumn, error) {
            // The server does not keep archive dates yet; the rest still goes.
            try await upsert(rows.map { row in
                var row = row
                row[SyncMapping.archiveDateColumn] = nil
                return row
            }, into: table)
        }
    }

    private static func lacksColumn(_ column: String, _ error: PostgrestError) -> Bool {
        error.code == "PGRST204" && error.message.contains("'\(column)'")
    }

    /// The table is not there yet (or the server has not noticed it).
    private static func lacksTable(_ error: PostgrestError) -> Bool {
        error.code == "42P01" || error.code == "PGRST205"
    }

    func versions(of ids: [String], in table: SyncTable) async throws -> [String: String] {
        var result: [String: String] = [:]
        // The IDs travel in the URL, so ask in portions.
        for start in stride(from: 0, to: ids.count, by: 100) {
            let portion = Array(ids[start..<min(start + 100, ids.count)])
            let rows: [SyncRow] = try await client.from(table.rawValue)
                .select("id, updated_at")
                .in("id", values: portion)
                .execute()
                .value
            for row in rows {
                if let id = row.string("id"), let version = row.string("updated_at") { result[id] = version }
            }
        }
        return result
    }

    func markDeleted(_ ids: [String], in table: SyncTable) async throws {
        guard case .string(let now) = SyncFormat.timestamp(.now) else { return }
        do {
            try await client.from(table.rawValue)
                .update(["deleted_at": now], returning: .minimal)
                .in("id", values: ids)
                .execute()
        } catch let error as PostgrestError where Self.refuses(error) {
            throw SyncError.accessRefused(error.message)
        }
    }
}

extension SupabaseSyncBackend {
    private static let areaPrefsTable = "user_area_prefs"

    /// The table is not there yet (or the server has not noticed it).
    private static func lacksAreaPrefs(_ error: PostgrestError) -> Bool {
        error.code == "42P01" || error.code == "PGRST205"
    }

    func areaPrefs() async throws -> [SyncRow]? {
        do {
            // Row level security leaves only the account's own rows.
            return try await client.from(Self.areaPrefsTable).select().execute().value
        } catch let error as PostgrestError where Self.lacksAreaPrefs(error) {
            return nil
        }
    }

    func saveAreaPrefs(_ rows: [SyncRow]) async throws -> Bool {
        let user = SyncFormat.value(try await client.auth.session.user.id)
        let full = rows.map { row -> SyncRow in
            var row = row
            row["user_id"] = user
            return row
        }
        do {
            try await client.from(Self.areaPrefsTable)
                .upsert(full, returning: .minimal)
                .execute()
            return true
        } catch let error as PostgrestError where Self.lacksAreaPrefs(error) {
            return false
        }
    }
}

extension SupabaseSyncBackend {
    func areaCurrencies() async throws -> [String: String]? {
        var result: [String: String] = [:]
        var from = 0
        while true {
            let page: [SyncRow]
            do {
                page = try await client.from(SyncTable.households.rawValue)
                    .select("id, currency")
                    .order("id")
                    .range(from: from, to: from + pageSize - 1)
                    .execute()
                    .value
            } catch let error as PostgrestError where error.code == "42703" || error.code == "PGRST204" {
                // The column does not exist yet.
                return nil
            }
            for row in page {
                if let id = row.string("id"), let currency = row.string("currency") { result[id] = currency }
            }
            from += page.count
            if page.count < pageSize { return result }
        }
    }

    func saveAreaCurrency(_ code: String, household: UUID) async throws -> AreaCurrencyWrite {
        do {
            // The access rules change nothing for anyone but the owner and say
            // nothing, so ask which rows were changed.
            let changed: [SyncRow] = try await client.from(SyncTable.households.rawValue)
                .update([SyncMapping.currencyColumn: code], returning: .representation)
                .eq("id", value: SyncFormat.key(household))
                .select("id")
                .execute()
                .value
            return changed.isEmpty ? .notOwner : .saved
        } catch let error as PostgrestError {
            // The trigger of the server raises for anyone but the owner; the
            // column check for a code it does not know.
            if error.code == "P0001" || error.code == "23514" { return .notOwner }
            if error.code == "42703" || error.code == "PGRST204" || Self.refuses(error) { return .unavailable }
            throw error
        }
    }
}

extension SupabaseSyncBackend {
    func accountRow(_ table: AccountSettingsTable) async throws -> SyncRow? {
        let user = try await BackendClient.shared.auth.session.user.id
        let rows: [SyncRow] = try await BackendClient.shared.from(table.rawValue)
            .select()
            .eq("id", value: SyncFormat.key(user))
            .execute()
            .value
        return rows.first
    }

    func saveAccountRow(_ values: SyncRow, in table: AccountSettingsTable) async throws {
        var row = values
        row["id"] = SyncFormat.value(try await BackendClient.shared.auth.session.user.id)
        try await BackendClient.shared.from(table.rawValue)
            .upsert(row, returning: .minimal)
            .execute()
    }
}

extension SupabaseSyncBackend {
    private var receipts: StorageFileApi {
        BackendClient.shared.storage.from(SyncReceipt.bucket)
    }

    func uploadReceipt(_ data: Data, path: String) async throws {
        do {
            _ = try await receipts.upload(
                path,
                data: data,
                options: FileOptions(contentType: SyncReceipt.contentType(of: data), upsert: true)
            )
        } catch let error as StorageError
            where error.statusCode == "413" || error.message.contains("row-level security") {
            throw SyncError.receiptRefused
        }
    }

    func downloadReceipt(path: String) async throws -> Data? {
        do {
            return try await receipts.download(path: path)
        } catch let error as StorageError where error.statusCode == "404" || error.error == "not_found" {
            return nil
        }
    }

    func deleteReceipts(_ paths: [String]) async throws {
        _ = try await receipts.remove(paths: paths)
    }

    /// Households only this account belongs to. Their files go with the
    /// account, so they have to be known before the account is deleted.
    func soleMemberHouseholds() async throws -> [UUID] {
        var result: [UUID] = []
        for household in try await householdIDs() {
            let members: [SyncRow] = try await BackendClient.shared.from("household_members")
                .select("user_id")
                .eq("household_id", value: SyncFormat.key(household))
                .execute()
                .value
            if members.count == 1 { result.append(household) }
        }
        return result
    }

    /// Removes every file of one household.
    func deleteReceipts(of household: UUID) async throws {
        let folder = SyncFormat.key(household)
        // One folder per transaction; repeat until none is left.
        while true {
            var paths: [String] = []
            for entry in try await receipts.list(path: folder) {
                for file in try await receipts.list(path: "\(folder)/\(entry.name)") {
                    paths.append("\(folder)/\(entry.name)/\(file.name)")
                }
            }
            guard !paths.isEmpty else { break }
            // The server skips files it does not allow to be removed without
            // saying so; without progress this would never end.
            let removed = try await receipts.remove(paths: paths)
            guard !removed.isEmpty else { throw SyncError.receiptsNotRemoved }
        }
    }
}

/// Where the memory of the last sync is kept, one file per account.
struct SyncStateStore {
    let url: URL

    init(user: UUID) {
        url = URL.applicationSupportDirectory
            .appending(path: "sync-state-\(SyncFormat.key(user)).json")
    }

    /// The memory of every account this device has synced with.
    static func all() -> [SyncStateStore] {
        let folder = URL.applicationSupportDirectory
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.compactMap { file in
            guard file.hasPrefix("sync-state-"), file.hasSuffix(".json"),
                  let user = UUID(uuidString: String(file.dropFirst("sync-state-".count).dropLast(".json".count)))
            else { return nil }
            return SyncStateStore(user: user)
        }
    }

    func load() -> SyncState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(SyncState.self, from: data) else { return SyncState() }
        return state
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    func save(_ state: SyncState) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }
}
