import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Behaves like the database: a counter per household, soft deletion, and
/// deleted rows stay deleted.
@MainActor
final class FakeSyncServer: SyncBackend {
    var tables: [SyncTable: [String: SyncRow]] = [:]
    var counters: [String: Int] = [:]
    var uploads = 0
    var failUploadsOf: SyncTable?
    /// Households another account owns; creating them fails.
    var foreignHouseholds: Set<String> = []
    /// Runs once while a download is in progress.
    var duringDownload: (() -> Void)?
    /// The server's clock for `updated_at`; every write moves it on a second.
    var time = Date(timeIntervalSince1970: 1_800_000_000)
    /// No connection: the first request fails.
    var offline = false
    /// On: amounts keep two decimal places, as the columns `numeric(14,2)` do.
    var roundsAmounts = false
    /// On: the server has no table for installment plans yet.
    var lacksPlans = false
    /// On: budgets have no column for the archive date yet.
    var lacksArchiveDates = false

    /// Households paused for the signed-in account, answering as the rules of
    /// `pro-pruefung-scharf.sql` do: the counter and inserts refuse, reads and
    /// updates find nothing and say nothing.
    var paused: Set<String> = []
    /// Households that refuse uploads although the account may sync.
    var refusing: Set<String> = []
    /// How many people are in an area; one if not set.
    var peopleInArea: [String: Int] = [:]
    /// Run once right before the server takes deletions or a file.
    var beforeDeletion: (() -> Void)?
    var beforeReceipt: (() -> Void)?

    func sharingStatus(of household: UUID) async throws -> SharingStatus? {
        let isPaused = paused.contains(SyncFormat.key(household))
        return SharingStatus(
            state: isPaused ? .paused : .active,
            shared: (peopleInArea[SyncFormat.key(household)] ?? 1) > 1,
            canSync: !isPaused
        )
    }

    struct Offline: Error {}
    /// What the database answers when a row of another account's area is written.
    struct RowLevelSecurity: Error {}

    /// On: each area belongs to the account that created it, as with real
    /// accounts. Off (most tests): one account sees everything.
    var separateAccounts = false
    /// Household key to the accounts that are members.
    var members: [String: Set<String>] = [:]
    /// Rows per call, to see that large uploads go in portions.
    var upsertSizes: [Int] = []
    var markDeletedSizes: [Int] = []

    /// The list of areas arrives, their rows do not.
    var failDownloads = false
    var offlineWhen: (() throws -> Bool)?

    /// Households the signed-in person has left.
    var left: Set<String> = []

    func householdIDs() async throws -> [UUID] {
        if offline { throw Offline() }
        return (tables[.households] ?? [:]).keys
            .filter { !left.contains($0) && mayWrite($0) }
            .compactMap(UUID.init(uuidString:))
    }

    func sharedHouseholdIDs() async throws -> Set<UUID> {
        Set(try await householdIDs().filter { (members[SyncFormat.key($0)]?.count ?? 0) > 1 })
    }

    func sequence(of household: UUID) async throws -> Int {
        if paused.contains(SyncFormat.key(household)) { throw SyncError.accessRefused("sharing paused") }
        return counters[SyncFormat.key(household)] ?? 0
    }

    func rows(_ table: SyncTable, household: UUID, after: Int, upTo: Int) async throws -> [SyncRow] {
        duringDownload?()
        duringDownload = nil
        if try offlineWhen?() == true { throw Offline() }
        if failDownloads { throw Offline() }
        if lacksPlans && table == .installmentPlans { throw SyncError.tableMissing }
        if paused.contains(SyncFormat.key(household)) { return [] }
        return (tables[table] ?? [:]).values.map { row in
            // A select returns every column, empty ones too.
            guard table == .budgets, !lacksArchiveDates, row["archived_at"] == nil else { return row }
            return row.merging(["archived_at": .null]) { old, _ in old }
        }.filter { row in
            let sequence = row.int("change_seq") ?? 0
            return row.string(table.householdColumn) == SyncFormat.key(household)
                && sequence > after && sequence <= upTo
        }
    }

    func createHousehold(_ row: SyncRow) async throws {
        let id = row.string("id") ?? ""
        if foreignHouseholds.contains(id) || (separateAccounts && tables[.households]?[id] != nil) {
            throw SyncError.householdBelongsToSomeoneElse
        }
        if separateAccounts { members[id] = [account] }
        var row = row
        // As the column does: its default is the euro, and a server without it
        // answers a row that has it with an error, which the app answers by
        // sending the row without.
        if supportsAreaCurrency {
            if row["currency"] == nil { row["currency"] = .string("EUR") }
            owners[id] = account
        } else if row["currency"] != nil {
            row["currency"] = nil
        }
        try store(row, in: .households)
    }

    func upsert(_ rows: [SyncRow], into table: SyncTable) async throws {
        if failUploadsOf == table { throw Offline() }
        if lacksPlans && table == .installmentPlans { throw SyncError.tableMissing }
        let households = Set(rows.compactMap { $0.string(table.householdColumn) })
        if !households.isDisjoint(with: paused.union(refusing)) {
            throw SyncError.accessRefused("new row violates row-level security policy")
        }
        upsertSizes.append(rows.count)
        for row in rows { try store(row, in: table) }
    }

    /// Row level security: only members write into an area, and a row of
    /// another area cannot be taken over by using its ID.
    private func mayWrite(_ household: String) -> Bool {
        guard separateAccounts, let accounts = members[household] else { return true }
        return accounts.contains(account)
    }

    var files: [String: Data] = [:]
    var fileUploads = 0
    var refusesReceipts = false

    var accountRows: [AccountSettingsTable: SyncRow] = [:]
    var accountUploads = 0

    func accountRow(_ table: AccountSettingsTable) async throws -> SyncRow? {
        accountRows[table]
    }

    func saveAccountRow(_ values: SyncRow, in table: AccountSettingsTable) async throws {
        accountRows[table, default: [:]].merge(values) { _, new in new }
        accountUploads += 1
    }

    func uploadReceipt(_ data: Data, path: String) async throws {
        beforeReceipt?()
        beforeReceipt = nil
        if refusesReceipts || paused.contains(String(path.prefix(36))) { throw SyncError.receiptRefused }
        files[path] = data
        fileUploads += 1
    }

    func downloadReceipt(path: String) async throws -> Data? { files[path] }

    func deleteReceipts(_ paths: [String]) async throws {
        for path in paths { files[path] = nil }
    }

    /// What deleting an area in the account leaves: nothing of it.
    func erase(_ household: String) {
        for table in SyncTable.allCases {
            tables[table] = tables[table]?.filter { $0.value.string(table.householdColumn) != household }
        }
        counters[household] = nil
    }

    func versions(of ids: [String], in table: SyncTable) async throws -> [String: String] {
        var result: [String: String] = [:]
        for id in ids {
            // Row level security: rows of other areas are not seen.
            guard let row = tables[table]?[id], mayWrite(row.string(table.householdColumn) ?? ""),
                  !paused.contains(row.string(table.householdColumn) ?? ""),
                  let version = row.string("updated_at") else { continue }
            result[id] = version
        }
        return result
    }

    /// Which person is signed in; each has their own sorting and archiving.
    var account = "a"
    /// "person" to "household key" to the row, as the table `user_area_prefs`.
    var areaPrefRows: [String: [String: SyncRow]] = [:]
    /// False: a database that does not have the table yet.
    var supportsAreaPrefs = true
    var areaPrefRequests = 0
    var areaPrefUploads = 0

    func areaPrefs() async throws -> [SyncRow]? {
        areaPrefRequests += 1
        guard supportsAreaPrefs else { return nil }
        // Only the own rows, and only of areas the person belongs to.
        let households = Set(try await householdIDs().map(SyncFormat.key))
        return (areaPrefRows[account] ?? [:]).filter { households.contains($0.key) }.map(\.value)
    }

    func saveAreaPrefs(_ rows: [SyncRow]) async throws -> Bool {
        guard supportsAreaPrefs else { return false }
        for row in rows {
            guard let household = row.string("household_id") else { continue }
            areaPrefRows[account, default: [:]][household, default: [:]].merge(row) { _, new in new }
            areaPrefUploads += 1
        }
        return true
    }

    /// False: a database without the column `households.currency`.
    var supportsAreaCurrency = true
    /// Household key to the account that owns it; unknown owners let anyone write.
    var owners: [String: String] = [:]
    var areaCurrencyRequests = 0
    var areaCurrencyWrites = 0

    func areaCurrencies() async throws -> [String: String]? {
        areaCurrencyRequests += 1
        guard supportsAreaCurrency else { return nil }
        var result: [String: String] = [:]
        for (id, row) in tables[.households] ?? [:] where mayWrite(id) {
            result[id] = row.string("currency") ?? "EUR"
        }
        return result
    }

    func saveAreaCurrency(_ code: String, household: UUID) async throws -> AreaCurrencyWrite {
        guard supportsAreaCurrency else { return .unavailable }
        let key = SyncFormat.key(household)
        if let owner = owners[key], owner != account { return .notOwner }
        tables[.households]?[key]?["currency"] = .string(code)
        areaCurrencyWrites += 1
        return .saved
    }

    /// False: a database without the column `budgets.limit_history`.
    var supportsLimitHistory = true
    var limitHistoryRequests = 0
    var limitHistoryWrites = 0

    func limitHistories() async throws -> [SyncRow]? {
        limitHistoryRequests += 1
        guard supportsLimitHistory else { return nil }
        return (tables[.budgets] ?? [:]).values.filter {
            let household = $0.string("household_id") ?? ""
            return mayWrite(household) && !paused.contains(household)
        }.map { row in
            row.filter { ["id", "spending_limit"].contains($0.key) }
                .merging(["limit_history": row["limit_history"] ?? .string("")]) { _, new in new }
        }
    }

    /// As the trigger does: `updated_at` stays, the counter moves on.
    func saveLimitHistory(_ history: String, budget: String) async throws {
        guard supportsLimitHistory, let household = tables[.budgets]?[budget]?.string("household_id"),
              mayWrite(household), !paused.contains(household) else { return }
        counters[household, default: 0] += 1
        tables[.budgets]?[budget]?["limit_history"] = .string(history)
        tables[.budgets]?[budget]?["change_seq"] = .int(counters[household]!)
        limitHistoryWrites += 1
    }

    /// The month the server's clock shows, for the limits it records.
    var limitMonth = BudgetLimits.monthNumber(.now)

    func markDeleted(_ ids: [String], in table: SyncTable) async throws {
        beforeDeletion?()
        beforeDeletion = nil
        markDeletedSizes.append(ids.count)
        for id in ids {
            guard var row = tables[table]?[id],
                  !paused.contains(row.string(table.householdColumn) ?? "") else { continue }
            row["deleted_at"] = SyncFormat.timestamp(time)
            try store(row, in: table)
        }
    }

    private func store(_ row: SyncRow, in table: SyncTable) throws {
        guard let id = row.string("id"), let household = row.string(table.householdColumn) else { return }
        var merged = tables[table]?[id] ?? [:]
        if let existing = merged.string(table.householdColumn), !mayWrite(existing) { throw RowLevelSecurity() }
        if !mayWrite(household) { throw RowLevelSecurity() }
        let deleted = merged["deleted_at"]
        let old = tables[table]?[id]
        merged.merge(row) { _, new in new }
        // As the trigger `stamp_budget_archive` does.
        if table == .budgets && !lacksArchiveDates {
            if merged.bool("is_archived") != true {
                if merged["archived_at"] != nil { merged["archived_at"] = .null }
            } else if old == nil {
                if merged.string("archived_at") == nil { merged["archived_at"] = SyncFormat.timestamp(time) }
            } else if old?.bool("is_archived") != true && merged["archived_at"] == old?["archived_at"] {
                merged["archived_at"] = SyncFormat.timestamp(time)
            }
        }
        // As the trigger `zz_keep_budget_limit_history` does.
        if table == .budgets, supportsLimitHistory, let before = old?.decimal("spending_limit"),
           let after = merged.decimal("spending_limit"), before != after, row["limit_history"] == nil,
           merged.string("deleted_at") == nil,
           old?.string("deleted_at") == nil || !(old?.string("limit_history") ?? "").isEmpty {
            merged["limit_history"] = .string(BudgetLimits.recording(
                after, instead: before, month: limitMonth, in: old?.string("limit_history") ?? ""
            ))
        }
        if roundsAmounts {
            for (key, value) in merged {
                guard case .number(var number) = value else { continue }
                var rounded = Decimal()
                NSDecimalRound(&rounded, &number, 2, .plain)
                merged[key] = .number(rounded)
            }
        }
        // As the database does: only an explicit null brings a deleted row back.
        if let deleted, deleted != .null, row["deleted_at"] != .null { merged["deleted_at"] = deleted }
        counters[household, default: 0] += 1
        merged["change_seq"] = .int(counters[household]!)
        time = time.addingTimeInterval(1)
        merged["updated_at"] = SyncFormat.timestamp(time)
        tables[table, default: [:]][id] = merged
        uploads += 1
    }
}

@MainActor
final class FakeDevice {
    let container: ModelContainer
    let server: FakeSyncServer
    var state = SyncState()
    /// Only set by tests of switching accounts.
    var account: UUID?
    var origins = CopyOrigins.standard
    /// The memory of other accounts this device synced with.
    var otherStates: [SyncState] = []
    /// What this device's clock says; by default a moment after the server's.
    var clockOverride: Date?
    var clock: Date {
        get { clockOverride ?? server.time.addingTimeInterval(1) }
        set { clockOverride = newValue }
    }
    var context: ModelContext { container.mainContext }

    init(server: FakeSyncServer) throws {
        self.server = server
        container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    @discardableResult
    func sync(localChanges: Bool = true) async throws -> SyncReport {
        try context.save()
        return try await SyncEngine(
            context: context,
            backend: server,
            loadState: { self.state },
            saveState: { self.state = $0 },
            now: { self.clock },
            account: account,
            origins: origins,
            otherStates: { self.otherStates }
        ).sync(localChanges: localChanges)
    }

    func all<Model: PersistentModel>(_ type: Model.Type) throws -> [Model] {
        try context.fetch(FetchDescriptor<Model>())
    }

    /// An area with one of everything.
    func fill() throws {
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let budget = Budget(name: "Essen", limit: 400, group: group)
        context.insert(budget)
        context.insert(Transaction(title: "Einkauf", amount: Decimal(string: "48.60")!, budget: budget, group: group))
        let cost = FixedCost(title: "Miete", amount: 850, budget: budget, group: group)
        context.insert(cost)
        let goal = SavingsGoal(name: "Urlaub", targetAmount: 1_200, fixedCost: cost, group: group)
        context.insert(goal)
        context.insert(SavingsContribution(amount: 50, goal: goal))
        context.insert(BudgetGroupMonthlyAllocation(monthStart: .now, amount: 900, group: group))
        try context.save()
    }
}

@MainActor
extension ElyraBudgetTests {
    private func pair() async throws -> (FakeSyncServer, FakeDevice, FakeDevice) {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let second = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()
        try await second.sync()
        return (server, first, second)
    }

    @Test func localPersonalJoinsTheAccountsPersonalOnFirstContact() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let personal = BudgetGroup.personal()
        first.context.insert(personal)
        first.context.insert(Transaction(title: "Brot", amount: 3, group: personal))
        try await first.sync()

        let second = try FakeDevice(server: server)
        let mine = BudgetGroup.personal()
        second.context.insert(mine)
        second.context.insert(Budget(name: "Essen", limit: 200, group: mine))
        let report = try await second.sync()

        #expect(report.problems.isEmpty)
        let groups = try second.all(BudgetGroup.self)
        #expect(groups.map(\.id) == [personal.id])
        #expect(try second.all(Budget.self).map(\.name) == ["Essen"])
        #expect(try second.all(Transaction.self).map(\.title) == ["Brot"])
        #expect(server.tables[.households]?.count == 1)
        #expect(server.tables[.budgets]?.count == 1)
    }

    @Test func twoPersonalAreasInTheAccountAreLeftAlone() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        first.context.insert(BudgetGroup.personal())
        first.context.insert(BudgetGroup.personal())
        try await first.sync()

        let second = try FakeDevice(server: server)
        second.context.insert(BudgetGroup.personal())
        try await second.sync()
        #expect(try second.all(BudgetGroup.self).count == 3)
    }

    @Test func leavingAnAreaDeletesNothingInTheAccount() async throws {
        let (server, first, second) = try await pair()
        let group = try #require(second.all(BudgetGroup.self).first)
        let key = SyncFormat.key(group.id)

        server.left = [key]
        try AreaMembers.forget(
            group, context: second.context,
            loadState: { second.state }, saveState: { second.state = $0 }
        )
        let uploads = server.uploads
        let report = try await second.sync()

        #expect(report.deletedRemotely == 0 && report.problems.isEmpty)
        #expect(try second.all(Transaction.self).isEmpty)
        // The device keeps an area of its own to book into.
        #expect(try second.all(BudgetGroup.self).map(\.name) == ["Persönlich"])
        try await first.sync()
        #expect(try first.all(Transaction.self).count == 1)
        #expect(server.uploads > uploads)

        // Joined again: everything comes back.
        server.left = []
        try await second.sync()
        #expect(try second.all(Transaction.self).count == 1)
    }

    @Test func deletingAnAreaInTheAccountDoesNotBringItBack() async throws {
        let (server, first, second) = try await pair()
        let group = try #require(first.all(BudgetGroup.self).first)
        let key = SyncFormat.key(group.id)

        try await AreaOwnership.deleteInAccount(
            group, among: first.all(BudgetGroup.self),
            delete: { _ in server.erase(key) },
            loadState: { first.state }, saveState: { first.state = $0 }
        )
        // A sync before the local copy is gone must not upload it again.
        let uploads = server.uploads
        let report = try await first.sync()
        #expect(server.uploads == uploads && report.lostAreas.isEmpty)

        try AreaMembers.forget(
            group, context: first.context,
            loadState: { first.state }, saveState: { first.state = $0 }
        )
        try await first.sync()
        #expect(try first.all(Transaction.self).isEmpty)
        #expect(server.tables[.households]?[key] == nil)

        // The other device is told and keeps its copy.
        let elsewhere = try await second.sync()
        #expect(elsewhere.lostAreas.map { SyncFormat.key($0.id) } == [key])
        #expect(try second.all(Transaction.self).count == 1)
        #expect(server.tables[.households]?[key] == nil)
    }

    @Test func aFailedDeletionChangesNothing() async throws {
        let (_, first, _) = try await pair()
        let group = try #require(first.all(BudgetGroup.self).first)
        let state = first.state

        await #expect(throws: FakeSyncServer.Offline.self) {
            try await AreaOwnership.deleteInAccount(
                group, among: first.all(BudgetGroup.self),
                delete: { _ in throw FakeSyncServer.Offline() },
                loadState: { first.state }, saveState: { first.state = $0 }
            )
        }
        #expect(first.state == state)
        #expect(try first.all(Transaction.self).count == 1)
    }

    @Test func thePersonalAreaIsNeverDeletedInTheAccount() async throws {
        let device = try FakeDevice(server: FakeSyncServer())
        let personal = BudgetGroup.personal()
        device.context.insert(personal)

        await #expect(throws: BudgetGroupRepositoryError.self) {
            try await AreaOwnership.deleteInAccount(
                personal, among: [personal],
                delete: { _ in Issue.record("Must not reach the server") },
                loadState: { device.state }, saveState: { device.state = $0 }
            )
        }
    }

    @Test func removingAnAreaSaysWhatDisappears() throws {
        func text(_ status: AccountAreaStatus) -> AccountRemovalText? {
            AccountRemovalText(status: status, name: "Haushalt", contents: "3 Buchungen")
        }
        let me = AreaMember(id: UUID(), name: "", isOwner: true, isMe: true)
        let other = AreaMember(id: UUID(), name: "Kim", isOwner: false, isMe: false)
        #expect(AccountAreaStatus(members: [me, other]) == .owner(others: 1))
        #expect(AccountAreaStatus(members: []) == .notInAccount)

        let shared = try #require(text(.owner(others: 1)))
        #expect(shared.button == "Bereich überall löschen")
        #expect(shared.message.contains("3 Buchungen") && shared.message.contains("Mitglieder (1)"))
        #expect(try #require(text(.owner(others: 0))).message.contains("Mitglieder") == false)
        #expect(try #require(text(.unknown)).message.contains("Im Konto ändert sich nichts"))
        let signedOut = try #require(text(.signedOut))
        #expect(signedOut.message.contains("3 Buchungen") && !signedOut.message.contains("Konto"))
        #expect(text(.member) == nil && text(.checking) == nil)
    }

    /// After 30 days the server keeps only the mark that something was deleted.
    @Test func anEmptiedDeletionStillReachesADeviceThatWasAway() async throws {
        let (server, first, second) = try await pair()
        let booking = try #require(first.all(Transaction.self).first)
        let key = SyncFormat.key(booking.id)
        first.context.delete(booking)
        try await first.sync()
        server.tables[.transactions]?[key]?["title"] = .string("")
        server.tables[.transactions]?[key]?["amount"] = .int(0)
        server.tables[.transactions]?[key]?["budget_id"] = .null

        let report = try await second.sync()
        #expect(report.problems.isEmpty)
        #expect(try second.all(Transaction.self).isEmpty)

        let new = try FakeDevice(server: server)
        try await new.sync()
        #expect(try new.all(Transaction.self).isEmpty)
    }

    @Test func aMonthlyBudgetCanBeSetAgainAfterRemovingIt() async throws {
        let (_, first, second) = try await pair()
        let group = try #require(first.all(BudgetGroup.self).first)
        for value in try first.all(BudgetGroupMonthlyAllocation.self) { first.context.delete(value) }
        try await first.sync()
        try await second.sync()
        #expect(try second.all(BudgetGroupMonthlyAllocation.self).isEmpty)

        first.context.insert(BudgetGroupMonthlyAllocation(monthStart: .now, amount: 700, group: group))
        try await first.sync()
        try await second.sync()
        #expect(try first.all(BudgetGroupMonthlyAllocation.self).map(\.amount) == [700])
        #expect(try second.all(BudgetGroupMonthlyAllocation.self).map(\.amount) == [700])
    }

    @Test func onlyABookingMadeByHandComesBackAfterDeletion() async throws {
        let (server, first, second) = try await pair()
        let id = DeterministicID.uuid(for: "fixedcost-booking|test")
        func book(on device: FakeDevice, automatic: Bool) throws {
            let group = try #require(device.all(BudgetGroup.self).first)
            let booking = Transaction(title: "Miete", amount: 850, group: group)
            booking.id = id
            booking.fixedCostID = try #require(device.all(FixedCost.self).first).id
            booking.fixedCostOccurrenceDate = .now
            booking.fixedCostBookingAutomatic = automatic
            device.context.insert(booking)
        }
        func has(_ device: FakeDevice) throws -> Bool {
            try device.all(Transaction.self).contains { $0.id == id }
        }
        func remove(on device: FakeDevice) throws {
            for value in try device.all(Transaction.self) where value.id == id {
                device.context.delete(value)
            }
        }

        try book(on: first, automatic: false)
        try await first.sync()
        try remove(on: first)
        try await first.sync()
        try book(on: first, automatic: false)
        try await first.sync()
        try await second.sync()
        #expect(try has(first) && has(second))

        // An automatic booking from a device that was away stays deleted.
        try remove(on: first)
        try await first.sync()
        try await second.sync()
        try book(on: second, automatic: true)
        try await second.sync()
        #expect(try !has(second))
        #expect(server.tables[.transactions]?[SyncFormat.key(id)]?.isDeleted == true)
    }

    @Test func memberListNamesTheOwnerAndMe() {
        let me = UUID()
        let other = UUID()
        let members = AreaMembers.members(
            rows: [
                ["user_id": SyncFormat.value(other), "role": .string("owner")],
                ["user_id": SyncFormat.value(me), "role": .string("member")]
            ],
            profiles: [["id": SyncFormat.value(other), "display_name": .string("Kim")]],
            me: me
        )
        #expect(members.map(\.title) == ["Kim", "Ohne Namen (du)"])
        #expect(members.map(\.isOwner) == [true, false])
    }

    @Test func syncCopiesEverythingToASecondDevice() async throws {
        let (_, _, second) = try await pair()

        let group = try #require(second.all(BudgetGroup.self).first)
        #expect(group.name == "Haushalt")
        let transaction = try #require(second.all(Transaction.self).first)
        #expect(transaction.amount == Decimal(string: "48.60"))
        #expect(transaction.budget?.name == "Essen")
        #expect(transaction.group === group)
        #expect(try second.all(SavingsGoal.self).first?.fixedCost?.title == "Miete")
        #expect(try second.all(SavingsContribution.self).first?.goal?.name == "Urlaub")
        #expect(group.monthlyBudget(for: .now) == 900)
    }

    @Test func syncWithoutChangesUploadsNothing() async throws {
        let (server, first, second) = try await pair()
        try await first.sync()
        let uploads = server.uploads

        let one = try await first.sync()
        let two = try await second.sync()

        #expect(server.uploads == uploads)
        #expect(one.uploaded == 0 && two.uploaded == 0, "\(one) \(two)")
    }

    @Test func idleSyncOnlyListensAndTheNextFullSyncUploads() async throws {
        let (server, first, second) = try await pair()
        // An edit here is not looked at by an idle run ...
        try #require(first.all(Transaction.self).first).title = "Lokal"
        let idle = try await first.sync(localChanges: false)
        #expect(idle.uploaded == 0)
        // ... but a full run sends it.
        let full = try await first.sync()
        #expect(full.uploaded > 0)
        // News from the server arrive in an idle run.
        try await second.sync()
        try #require(second.all(Transaction.self).first).title = "Vom Zweitgerät"
        try await second.sync()
        let received = try await first.sync(localChanges: false)
        #expect(received.received > 0)
        #expect(try first.all(Transaction.self).map(\.title) == ["Vom Zweitgerät"])
        _ = server
    }

    @Test func idleSyncKeepsLocalEditAndDeletionNotYetUploaded() async throws {
        let (_, first, second) = try await pair()
        // Edited here, changed meanwhile elsewhere.
        try #require(first.all(Transaction.self).first).title = "Lokal"
        try #require(second.all(Transaction.self).first).title = "Anderswo"
        try await second.sync()
        try await first.sync(localChanges: false)
        #expect(try first.all(Transaction.self).map(\.title) == ["Lokal"])
        // Deleted here, changed meanwhile elsewhere: not brought back.
        let (_, third, fourth) = try await pair()
        third.context.delete(try #require(third.all(Transaction.self).first))
        try #require(fourth.all(Transaction.self).first).title = "Anderswo"
        try await fourth.sync()
        try await third.sync(localChanges: false)
        #expect(try third.all(Transaction.self).isEmpty)
    }

    @Test func aRunThatDidNotFinishAsksForAFullOneAgain() {
        var plan = SyncRunPlan()
        plan.ask(localChanges: true)
        let first = plan.take()
        // An idle ask asks for nothing.
        plan.ask(localChanges: false)
        let idle = plan.take()
        // The full run failed: the next ask, even an idle one, is full.
        plan.retry()
        plan.ask(localChanges: false)
        let afterFailure = plan.take()
        let once = plan.take()
        #expect(first && !idle && afterFailure && !once)
        var report = SyncReport()
        #expect(!SyncRunPlan.needsRetry(report))
        report.problems = ["x"]
        #expect(SyncRunPlan.needsRetry(report))
        report = SyncReport()
        report.pausedAreas = [UUID(): SharingStatus(state: .paused, shared: false, canSync: false)]
        #expect(SyncRunPlan.needsRetry(report))
    }

    @Test func liveSyncRunsFullAfterASaveAndAfterFiveMinutes() {
        let pending = LiveSync.Pending()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(pending.takeFull(now: start, interval: 300))
        #expect(!pending.takeFull(now: start.addingTimeInterval(15), interval: 300))
        pending.localChanges = true
        #expect(pending.takeFull(now: start.addingTimeInterval(30), interval: 300))
        #expect(!pending.takeFull(now: start.addingTimeInterval(200), interval: 300))
        #expect(pending.takeFull(now: start.addingTimeInterval(331), interval: 300))
    }

    @Test func syncTransfersEditsAndDeletions() async throws {
        let (_, first, second) = try await pair()
        let transaction = try #require(second.all(Transaction.self).first)
        transaction.title = "Wocheneinkauf"
        second.context.delete(try #require(second.all(SavingsGoal.self).first))
        try await second.sync()
        try await first.sync()

        #expect(try first.all(Transaction.self).map(\.title) == ["Wocheneinkauf"])
        #expect(try first.all(SavingsGoal.self).isEmpty)
        #expect(try first.all(SavingsContribution.self).isEmpty)
    }

    @Test func syncKeepsDeletionAgainstLaterEdit() async throws {
        let (_, first, second) = try await pair()
        first.context.delete(try #require(first.all(Transaction.self).first))
        try #require(second.all(Transaction.self).first).title = "noch bearbeitet"
        try await first.sync()
        try await second.sync()
        try await first.sync()

        #expect(try first.all(Transaction.self).isEmpty)
        #expect(try second.all(Transaction.self).isEmpty)
    }

    @Test func syncConflictEndsWithTheSameValueOnBothDevices() async throws {
        let (_, first, second) = try await pair()
        try #require(first.all(Budget.self).first).limit = 500
        try #require(second.all(Budget.self).first).limit = 600
        try await first.sync()
        try await second.sync()
        try await first.sync()

        #expect(try first.all(Budget.self).first?.limit == 600)
        #expect(try second.all(Budget.self).first?.limit == 600)
    }

    @Test func syncResumesAfterInterruptedUpload() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        try first.fill()
        server.failUploadsOf = .transactions
        let interrupted = try await first.sync()
        #expect(!interrupted.problems.isEmpty)

        server.failUploadsOf = nil
        try await first.sync()
        let second = try FakeDevice(server: server)
        try await second.sync()

        #expect(try second.all(Transaction.self).count == 1)
        #expect(try second.all(Budget.self).count == 1)
        #expect(try second.all(SavingsContribution.self).count == 1)
    }

    @Test func syncDoesNotLetAStaleCopyOverwriteTheServer() async throws {
        let (server, first, _) = try await pair()
        try #require(first.all(Budget.self).first).limit = 700
        try await first.sync()

        // A device with the same data but no memory of earlier syncs.
        let stale = try FakeDevice(server: server)
        let id = try #require(first.all(BudgetGroup.self).first).id
        let group = BudgetGroup(name: "alter Stand")
        group.id = id
        stale.context.insert(group)
        try await stale.sync()
        try await first.sync()

        #expect(try first.all(BudgetGroup.self).first?.name == "Haushalt")
        #expect(try stale.all(Budget.self).first?.limit == 700)
    }

    @Test func syncKeepsEditsMadeWhileItIsRunning() async throws {
        let (server, first, second) = try await pair()
        let budget = try #require(first.all(Budget.self).first)
        let transaction = try #require(first.all(Transaction.self).first)
        budget.limit = 500
        // While the upload of 500 is read back, the user keeps editing.
        server.duringDownload = {
            budget.limit = 650
            first.context.delete(transaction)
            try? first.context.save()
        }

        try await first.sync()
        #expect(budget.limit == 650)
        #expect(try first.all(Transaction.self).isEmpty)

        try await first.sync()
        try await second.sync()
        #expect(try second.all(Budget.self).first?.limit == 650)
        #expect(try second.all(Transaction.self).isEmpty)
    }

    @Test func syncContinuesWithOtherAreasWhenOneFails() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        let foreign = BudgetGroup(name: "Von Sophie")
        let own = BudgetGroup(name: "Meins")
        device.context.insert(foreign)
        device.context.insert(own)
        server.foreignHouseholds = [SyncFormat.key(foreign.id)]

        let report = try await device.sync()

        #expect(report.problems.count == 1)
        #expect(server.tables[.households]?[SyncFormat.key(own.id)] != nil)
        #expect(server.tables[.households]?[SyncFormat.key(foreign.id)] == nil)
    }

    @Test func aLostAreaIsNamedAndCanBeKeptWithoutFurtherReports() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        let group = BudgetGroup(name: "Belegtest")
        device.context.insert(group)
        try await device.sync()
        // Removed from the area, or it was deleted in the account.
        server.tables[.households]?[SyncFormat.key(group.id)] = nil

        let lost = try await device.sync()
        #expect(lost.lostAreas == [SyncLostArea(id: group.id, name: "Belegtest")])
        #expect(lost.problems.isEmpty)

        device.state.households[SyncFormat.key(group.id)]?.detached = true
        let kept = try await device.sync()
        #expect(kept.lostAreas.isEmpty && kept.problems.isEmpty)
        #expect(try device.all(BudgetGroup.self).count == 1)
        #expect(server.tables[.households]?[SyncFormat.key(group.id)] == nil)
    }

    @Test func syncRefusesToEmptyTheServer() async throws {
        let (server, first, _) = try await pair()
        let group = try #require(first.all(BudgetGroup.self).first)
        for index in 0..<30 {
            first.context.insert(Transaction(title: "T\(index)", amount: 1, group: group))
        }
        try await first.sync()
        for transaction in try first.all(Transaction.self) {
            first.context.delete(transaction)
        }

        let report = try await first.sync()

        #expect(!report.problems.isEmpty)
        #expect(report.deletedRemotely == 0)
        #expect(server.tables[.transactions]?.values.contains { $0.isDeleted } == false)
    }
}
