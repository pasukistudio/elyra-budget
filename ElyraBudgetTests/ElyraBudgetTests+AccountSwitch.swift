import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

extension FakeDevice {
    /// The engine of this device, for the steps that run without a sync.
    var engine: SyncEngine {
        SyncEngine(
            context: context,
            backend: server,
            loadState: { self.state },
            saveState: { self.state = $0 },
            now: { self.clock }
        )
    }
}

/// Account switch, held deletions and the other steps around the sync, each
/// against the fake server.
@MainActor
extension ElyraBudgetTests {
    // MARK: - Data into another account (H1)

    /// One area with a booking whose IDs are derived from the fixed cost, as
    /// the scheduler makes them.
    private func filledWithBooking(_ device: FakeDevice) throws -> Date {
        try device.fill()
        let cost = try #require(device.all(FixedCost.self).first)
        let due = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
        try FixedCostScheduler.book(
            fixedCost: cost, dueDate: due,
            savingsGoals: device.all(SavingsGoal.self), modelContext: device.context
        )
        return due
    }

    @Test func keepingTheDataCopiesItIntoTheNewAccountAndLeavesTheOldOneAlone() async throws {
        let server = FakeSyncServer()
        server.separateAccounts = true
        server.account = "a"
        let device = try FakeDevice(server: server)
        let due = try filledWithBooking(device)
        try await device.sync()
        let before = server.tables
        let counts = try (device.all(Transaction.self).count, device.all(SavingsContribution.self).count)

        // Another account on the same device: nothing of the old IDs may be written.
        server.account = "b"
        let earlier = device.state
        device.state = SyncState()
        let held = try await device.sync()
        #expect(!held.problems.isEmpty)
        #expect(server.tables[.transactions]?.count == before[.transactions]?.count)

        device.state = SyncState()
        let foreign = Set(earlier.households.keys.compactMap(UUID.init(uuidString:)))
        try AccountTakeover.keepData(device.context, user: UUID(), foreign: foreign, defaults: try scratchDefaults()) {}
        let report = try await device.sync()

        #expect(report.problems.isEmpty)
        // The old account is as it was.
        for table in SyncTable.allCases {
            for (id, row) in before[table] ?? [:] {
                #expect(server.tables[table]?[id] == row)
            }
        }
        // The new account has a full copy under new IDs.
        let group = try #require(device.all(BudgetGroup.self).first)
        #expect(!foreign.contains(group.id))
        #expect(server.members[SyncFormat.key(group.id)] == ["b"])
        #expect(try device.all(Transaction.self).count == counts.0)
        #expect(try device.all(SavingsContribution.self).count == counts.1)
        let copied = server.tables[.transactions]?.values.filter { $0.string("household_id") == SyncFormat.key(group.id) }
        #expect(copied?.count == counts.0)

        // The booking still points to its fixed cost and redemption, and its ID
        // is the one the scheduler would derive now.
        let cost = try #require(device.all(FixedCost.self).first)
        let booking = try #require(device.all(Transaction.self).first { $0.fixedCostID != nil })
        #expect(booking.fixedCostID == cost.id)
        let marker = FixedCostScheduler.marker(for: cost.id, date: due)
        #expect(booking.id == DeterministicID.uuid(for: "fixedcost-booking|" + marker))
        let redemption = try #require(device.all(SavingsContribution.self).first { $0.transactionID != nil })
        #expect(redemption.transactionID == booking.id)
        #expect(booking.savingsContributionID == redemption.id)
        #expect(redemption.id == DeterministicID.uuid(for: "fixedcost-redemption|" + marker))

        // The scheduler does not book the same date a second time.
        try FixedCostScheduler.book(
            fixedCost: cost, dueDate: due,
            savingsGoals: device.all(SavingsGoal.self), modelContext: device.context
        )
        #expect(try device.all(Transaction.self).count == counts.0)

        // A second device of the new account gets everything.
        let second = try FakeDevice(server: server)
        try await second.sync()
        #expect(try second.all(Transaction.self).count == counts.0)
        #expect(try second.all(FixedCost.self).map(\.id) == [cost.id])
    }

    @Test func keepingTheDataTwiceChangesNothingMore() throws {
        let device = try FakeDevice(server: FakeSyncServer())
        try device.fill()
        let own = BudgetGroup(name: "Nur hier")
        device.context.insert(own)
        try device.context.save()
        let group = try #require(device.all(BudgetGroup.self).first { $0.name == "Haushalt" })
        let oldID = group.id
        let ownID = own.id
        let user = UUID()
        let defaults = try scratchDefaults()
        defaults.set(oldID.uuidString, forKey: "elyraBudget.selectedBudgetGroupID")

        try AccountCopy.renew([oldID], for: user, in: device.context, defaults: defaults)
        let newID = group.id
        #expect(newID != oldID)
        // An area that was never in the old account keeps its ID.
        #expect(own.id == ownID)
        #expect(defaults.string(forKey: "elyraBudget.selectedBudgetGroupID") == newID.uuidString)

        // Interrupted and run again: the same result.
        let ids = try device.all(Transaction.self).map(\.id)
        try AccountCopy.renew([oldID], for: user, in: device.context, defaults: defaults)
        #expect(group.id == newID)
        #expect(try device.all(Transaction.self).map(\.id) == ids)
    }

    private func scratchDefaults() throws -> UserDefaults {
        let name = "AccountSwitch-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: - Held deletions (H2)

    private func areaWithMany(_ server: FakeSyncServer) async throws -> (FakeDevice, FakeDevice, BudgetGroup) {
        let first = try FakeDevice(server: server)
        try first.fill()
        let group = try #require(first.all(BudgetGroup.self).first)
        for index in 0..<30 {
            first.context.insert(Transaction(title: "T\(index)", amount: 1, group: group))
        }
        try await first.sync()
        let second = try FakeDevice(server: server)
        try await second.sync()
        return (first, second, group)
    }

    @Test func heldDeletionsGoThroughOnceConfirmed() async throws {
        let server = FakeSyncServer()
        let (first, second, group) = try await areaWithMany(server)
        for item in try first.all(Transaction.self) { first.context.delete(item) }

        let held = try await first.sync()
        #expect(held.heldDeletions == [SyncHeldDeletions(id: group.id, name: "Haushalt", count: 31)])
        #expect(server.tables[.transactions]?.values.contains { $0.isDeleted } == false)
        // Without an answer it stays held, and nothing else gets lost.
        #expect(try await first.sync().heldDeletions.count == 1)

        first.state.allowDeletions(in: group.id, count: 31)
        let report = try await first.sync()
        #expect(report.heldDeletions.isEmpty && report.problems.isEmpty)
        #expect(report.deletedRemotely == 31)
        try await second.sync()
        #expect(try second.all(Transaction.self).isEmpty)

        // The confirmation is used up: the next large deletion is held again.
        #expect(first.state.households[SyncFormat.key(group.id)]?.allowedDeletions == nil)
    }

    @Test func aConfirmationDoesNotCoverMoreDeletionsThanShown() async throws {
        let server = FakeSyncServer()
        let (first, _, group) = try await areaWithMany(server)
        let items = try first.all(Transaction.self)
        for item in items.prefix(25) { first.context.delete(item) }
        _ = try await first.sync()
        first.state.allowDeletions(in: group.id, count: 25)
        // Meanwhile more are gone.
        for item in items.dropFirst(25) { first.context.delete(item) }

        let report = try await first.sync()
        #expect(report.heldDeletions.map(\.count) == [31])
        #expect(server.tables[.transactions]?.values.contains { $0.isDeleted } == false)
    }

    @Test func heldDeletionsCanBeUndoneFromTheAccount() async throws {
        let server = FakeSyncServer()
        let (first, _, group) = try await areaWithMany(server)
        // A booking changed here is not lost by restoring the others.
        let kept = try #require(first.all(Transaction.self).first { $0.title == "T0" })
        kept.title = "T0 geändert"
        for item in try first.all(Transaction.self) where item.id != kept.id { first.context.delete(item) }
        _ = try await first.sync()

        try first.engine.restoreMissing(in: group.id)
        let report = try await first.sync()

        #expect(report.problems.isEmpty && report.deletedRemotely == 0)
        #expect(try first.all(Transaction.self).count == 31)
        #expect(server.tables[.transactions]?.values.contains { $0.isDeleted } == false)
        #expect(server.tables[.transactions]?[SyncFormat.key(kept.id)]?.string("title") == "T0 geändert")
        // Nothing left to do afterwards.
        let uploads = server.uploads
        try await first.sync()
        #expect(server.uploads == uploads)
    }

    // MARK: - Portions (H6)

    @Test func largeAreasGoInPortions() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        let group = BudgetGroup(name: "Groß")
        device.context.insert(group)
        for index in 0..<1_100 {
            device.context.insert(Transaction(title: "T\(index)", amount: 1, group: group))
        }
        try await device.sync()
        #expect((server.upsertSizes.max() ?? 0) <= SyncEngine.uploadPortion)
        #expect(server.tables[.transactions]?.count == 1_100)

        let gone = try device.all(Transaction.self).prefix(250)
        for item in gone { device.context.delete(item) }
        let report = try await device.sync()
        #expect(report.deletedRemotely == 250)
        #expect(server.markDeletedSizes == [100, 100, 50])

        // A second device gets all that is left.
        let second = try FakeDevice(server: server)
        try await second.sync()
        #expect(try second.all(Transaction.self).count == 850)
    }

    // MARK: - Conflicts without the automatic sync (H7)

    @Test func aChangeIsDatedWhenSavedEvenWithoutTheAutomaticSync() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let second = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()
        try await second.sync()
        let budget = try #require(first.all(Budget.self).first)

        // Changed here early; only the save is noted, nothing is synced.
        budget.name = "Früh geändert"
        try first.context.save()
        first.clock = Date(timeIntervalSince1970: 1_800_000_100)
        try first.engine.noteChanges()

        // Changed later on the other device and uploaded.
        let other = try #require(second.all(Budget.self).first)
        other.name = "Später geändert"
        server.time = Date(timeIntervalSince1970: 1_800_000_500)
        try await second.sync()

        // The person syncs by hand much later: the newer change stays.
        first.clock = Date(timeIntervalSince1970: 1_800_000_900)
        let report = try await first.sync()
        #expect(report.supersededLocally == 1)
        #expect(server.tables[.budgets]?[SyncFormat.key(budget.id)]?.string("name") == "Später geändert")
        #expect(budget.name == "Später geändert")
    }

    // MARK: - Receipts of another folder (H13)

    @Test func aReceiptPathOfAnotherAreaIsNotFetched() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()
        let item = try #require(first.all(Transaction.self).first)
        let household = try #require(item.group?.id)
        let foreign = SyncReceipt.path(household: UUID(), transaction: UUID(), filename: "fremd.jpg")
        server.files[foreign] = Data([0xFF, 0xD8, 9])
        var row = try #require(server.tables[.transactions]?[SyncFormat.key(item.id)])
        row[SyncReceipt.column] = .string(foreign)
        try await server.upsert([row], into: .transactions)

        let second = try FakeDevice(server: server)
        try await second.sync()
        let copy = try #require(second.all(Transaction.self).first)
        #expect(copy.receiptData == nil && copy.receiptFilename == nil)

        let own = SyncReceipt.path(household: household, transaction: item.id, filename: "a.jpg")
        #expect(SyncReceipt.belongs(own, household: household, transaction: SyncFormat.key(item.id)))
        #expect(!SyncReceipt.belongs(foreign, household: household, transaction: SyncFormat.key(item.id)))
        #expect(!SyncReceipt.belongs("\(SyncFormat.key(household))/../x", household: household, transaction: SyncFormat.key(item.id)))
    }

    // MARK: - Currency (H12)

    @Test func theCurrencyFollowsToAnotherDevice() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let second = try FakeDevice(server: server)
        first.context.insert(UserSettings(name: "Alex", currencyRawValue: "CHF"))
        second.context.insert(UserSettings())

        try await first.sync()
        try await second.sync()
        #expect(server.accountRows[.userSettings]?.string("currency") == "CHF")
        #expect(try second.all(UserSettings.self).first?.currencyRawValue == "CHF")
    }

    @Test func aDeviceSyncedBeforeTheCurrencyKeepsItsChoiceOrTakesTheAccounts() async throws {
        let older: [String: String] = ["appearance": "system", "accent_color": "blue", "custom_accent_hex": "#007AFF"]

        // A device with its own currency sends it.
        let server = FakeSyncServer()
        server.accountRows[.userSettings] = [
            "appearance": .string("system"), "accent_color": .string("blue"),
            "custom_accent_hex": .string("#007AFF"), "currency": .string("EUR")
        ]
        let chosen = try FakeDevice(server: server)
        chosen.context.insert(UserSettings(currencyRawValue: "USD"))
        chosen.state.account = ["user_settings": older]
        try await chosen.sync()
        #expect(server.accountRows[.userSettings]?.string("currency") == "USD")

        // A device left on the default takes the account's.
        let plain = try FakeDevice(server: server)
        plain.context.insert(UserSettings())
        plain.state.account = ["user_settings": older]
        try await plain.sync()
        #expect(try plain.all(UserSettings.self).first?.currencyRawValue == "USD")
        #expect(server.accountRows[.userSettings]?.string("currency") == "USD")

        // A currency this app does not know is not taken.
        server.accountRows[.userSettings]?["currency"] = .string("XYZ")
        try await plain.sync()
        #expect(try plain.all(UserSettings.self).first?.currencyRawValue == "USD")
    }

    // MARK: - Invitations (H5, H11)

    @Test func anInvitationWaitsUntilTheAreaIsInTheAccount() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        let group = BudgetGroup(name: "Haushalt")
        device.context.insert(group)
        try device.context.save()

        // The sync did not upload the area (running elsewhere, held, failed).
        var created: [UUID] = []
        await #expect(throws: InvitationError.notUploaded) {
            try await HouseholdInvitation.afterUpload(
                of: group.id,
                sync: {},
                households: { try await server.householdIDs() },
                create: { created.append($0); return "CODE" }
            )
        }
        #expect(created.isEmpty)

        let code = try await HouseholdInvitation.afterUpload(
            of: group.id,
            sync: { _ = try? await device.sync() },
            households: { try await server.householdIDs() },
            create: { created.append($0); return "CODE" }
        )
        #expect(code == "CODE" && created == [group.id])
    }

    // MARK: - Live sync and background time (H8, H9)

    @Test func liveSyncRunsOnlyWhileSignedIn() {
        #expect(LiveSyncMode.of(automatic: true, active: true, signedIn: true) == .live)
        #expect(LiveSyncMode.of(automatic: true, active: true, signedIn: false) == .off)
        #expect(LiveSyncMode.of(automatic: false, active: true, signedIn: true) == .noteOnly)
        #expect(LiveSyncMode.of(automatic: false, active: true, signedIn: false) == .off)
        #expect(LiveSyncMode.of(automatic: true, active: false, signedIn: true) == .off)
    }

    @Test func backgroundTimeIsHandedBackOnceAlsoWhenItRunsOut() async {
        var ended: [Int] = []
        var finished = false
        await BackgroundTime.run(
            begin: { _ in 7 },
            end: { ended.append($0) },
            work: { finished = true }
        )
        #expect(finished && ended == [7])

        // iOS ends the time while the sync still runs.
        ended = []
        var expire: (@MainActor @Sendable () -> Void)?
        var cancelled = false
        await BackgroundTime.run(
            begin: { expired in expire = expired; return 9 },
            end: { ended.append($0) },
            work: {
                expire?()
                try? await Task.sleep(for: .seconds(5))
                cancelled = Task.isCancelled
            }
        )
        #expect(cancelled && ended == [9])
    }

    // MARK: - Deleting the account again after a timeout (H4)

    @Test func aSecondDeletionAfterATimeoutStillRemovesTheFiles() async throws {
        struct Timeout: Error {}
        let area = UUID()
        var memory: [UUID] = []
        var serverHasAccount = true
        var removed: [UUID] = []
        var finished = false

        // The server deletes the account, but the answer does not arrive.
        await #expect(throws: Timeout.self) {
            try await AccountDeletion.run(
                households: { serverHasAccount ? [area] : [] },
                remembered: { memory },
                remember: { memory = $0 },
                deleteAccount: { serverHasAccount = false; throw Timeout() },
                deleteFiles: { removed.append($0) },
                finish: { finished = true }
            )
        }
        #expect(removed.isEmpty && memory == [area])

        // The second try no longer sees the area, but remembers it.
        try await AccountDeletion.run(
            households: { serverHasAccount ? [area] : [] },
            remembered: { memory },
            remember: { memory = $0 },
            deleteAccount: {},
            deleteFiles: { removed.append($0) },
            finish: { finished = true }
        )
        #expect(removed == [area] && finished && memory.isEmpty)
    }

    // MARK: - Deleting an area (H3, app side)

    @Test func anAreaGoesBeforeItsFilesWhereTheServerKeepsANote() async throws {
        let area = UUID()
        var steps: [String] = []
        try await AreaDeletionOrder.run(
            area,
            deleteNoted: { _ in steps.append("area with note"); return true },
            mayDelete: { _ in steps.append("may"); return true },
            deleteFiles: { _ in steps.append("files") },
            deleteArea: { _ in steps.append("area") },
            finish: { _ in steps.append("finish") }
        )
        #expect(steps == ["area with note", "files", "finish"])

        // A file that stays does not undo the deletion; the note stays.
        struct Failure: Error {}
        steps = []
        try await AreaDeletionOrder.run(
            area,
            deleteNoted: { _ in true },
            mayDelete: { _ in true },
            deleteFiles: { _ in throw Failure() },
            deleteArea: { _ in },
            finish: { _ in steps.append("finish") }
        )
        #expect(steps.isEmpty)
    }

    @Test func anOlderServerDeletesAnAreaAsBefore() async throws {
        let area = UUID()
        var steps: [String] = []
        try await AreaDeletionOrder.run(
            area,
            deleteNoted: { _ in false },
            mayDelete: { _ in steps.append("may"); return true },
            deleteFiles: { _ in steps.append("files") },
            deleteArea: { _ in steps.append("area") },
            finish: { _ in steps.append("finish") }
        )
        #expect(steps == ["may", "files", "area"])

        steps = []
        await #expect(throws: AreaOwnershipError.self) {
            try await AreaDeletionOrder.run(
                area,
                deleteNoted: { _ in false },
                mayDelete: { _ in false },
                deleteFiles: { _ in steps.append("files") },
                deleteArea: { _ in steps.append("area") },
                finish: { _ in }
            )
        }
        #expect(steps.isEmpty)
    }

    // MARK: - Resetting the device (H10)

    @Test func resettingTheDeviceWritesABackupFirst() throws {
        let device = try FakeDevice(server: FakeSyncServer())
        try device.fill()
        let folder = URL.temporaryDirectory.appending(path: "Sicherungen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try scratchDefaults()

        try AccountTakeover.resetDevice(device.context, backupDirectory: folder, defaults: defaults)
        #expect(try !AccountTakeover.hasLocalData(device.context))

        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let data = try Data(contentsOf: try #require(files.first))
        try ElyraBudgetBackupService.importData(data, into: device.context)
        #expect(try device.all(Transaction.self).map(\.title) == ["Einkauf"])

        // Without a place for the backup nothing is removed.
        let blocked = folder.appending(path: "Datei")
        try Data().write(to: blocked)
        #expect(throws: (any Error).self) {
            try AccountTakeover.resetDevice(device.context, backupDirectory: blocked, defaults: defaults)
        }
        #expect(try AccountTakeover.hasLocalData(device.context))
    }
}

@MainActor
extension ElyraBudgetTests {
    /// The backup is the only copy of the old data. The person is offered it,
    /// so the reset has to hand over exactly the file it wrote.
    @Test func resettingTheDeviceReturnsTheBackupFile() throws {
        let device = try FakeDevice(server: FakeSyncServer())
        try device.fill()
        let folder = URL.temporaryDirectory.appending(path: "Sicherungen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try scratchDefaults()

        let backup = try AccountTakeover.resetDevice(device.context, backupDirectory: folder, defaults: defaults)

        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(backup.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(backup.lastPathComponent.hasPrefix("ElyraBudget-vor-Zuruecksetzen-"))
        let data = try Data(contentsOf: backup)
        try ElyraBudgetBackupService.importData(data, into: device.context)
        #expect(try device.all(Transaction.self).map(\.title) == ["Einkauf"])
    }
}
