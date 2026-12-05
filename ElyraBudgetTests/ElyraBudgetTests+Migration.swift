import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
@MainActor
private func assistant(
    for device: FakeDevice,
    defaults: UserDefaults,
    join: @escaping (String) async throws -> Void = { _ in }
) -> MigrationModel {
    MigrationModel(context: device.context, dependencies: .init(
        backend: device.server,
        loadState: { device.state },
        saveState: { device.state = $0 },
        join: join,
        backupDirectory: URL.temporaryDirectory.appending(path: UUID().uuidString),
        defaults: defaults
    ))
}

@MainActor
private func run(_ model: MigrationModel) async {
    model.start()
    model.chooseSituation(signedIn: true)
    await model.backUpAndCheck()
}

@MainActor
extension ElyraBudgetTests {
    private func emptyDefaults() -> UserDefaults {
        UserDefaults(suiteName: "migration-\(UUID().uuidString)")!
    }

    @Test func migrationBacksUpTransfersAndCounts() async throws {
        let device = try FakeDevice(server: FakeSyncServer())
        try device.fill()
        let defaults = emptyDefaults()
        let model = assistant(for: device, defaults: defaults)

        await run(model)

        #expect(model.step == .done(.init(budgets: 1, transactions: 1, fixedCosts: 1, savingsGoals: 1)))
        let backup = try #require(model.backupURL)
        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(defaults.bool(forKey: SwitchStage.completedKey))
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey))
        #expect(try device.all(Transaction.self).count == 1)
    }

    @Test func migrationKeepsEverythingAsItWasWhenTheUploadFails() async throws {
        let server = FakeSyncServer()
        server.failUploadsOf = .transactions
        let device = try FakeDevice(server: server)
        try device.fill()
        let defaults = emptyDefaults()
        let model = assistant(for: device, defaults: defaults)

        await run(model)

        guard case .failed = model.step else {
            Issue.record("expected a failure, got \(model.step)")
            return
        }
        #expect(!defaults.bool(forKey: SwitchStage.completedKey))
        #expect(!defaults.bool(forKey: SyncCoordinator.automaticKey))

        server.failUploadsOf = nil
        model.retry()
        await model.backUpAndCheck()
        guard case .done = model.step else {
            Issue.record("expected success, got \(model.step)")
            return
        }
    }

    @Test func migrationStopsOnDataThatCannotBeTransferred() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        // Not repairable by itself: an impossible day of the month.
        let group = try #require(device.all(BudgetGroup.self).first)
        let broken = FixedCost(title: "Kaputt", amount: 5, group: group)
        broken.dayOfMonth = 40
        device.context.insert(broken)
        let model = assistant(for: device, defaults: emptyDefaults())

        await run(model)

        #expect(model.step == .failed(["1 ungültige Tage im Monat"]))
        #expect(server.uploads == 0)
    }

    /// Entries without an area, doubled IDs and long amounts are repaired
    /// instead of stopping the switch, and the person is told.
    @Test func migrationRepairsWhatItCanAndGoesOn() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        device.context.insert(Transaction(title: "Ohne Bereich", amount: Decimal(string: "5.004")!))
        let model = assistant(for: device, defaults: emptyDefaults())

        await run(model)

        guard case .done = model.step else {
            Issue.record("expected success, got \(model.step)")
            return
        }
        #expect(model.repairSummary?.contains("1 Einträge ohne Bereich einem Bereich zugeordnet") == true)
        #expect(model.repairSummary?.contains("1 Beträge auf zwei Nachkommastellen gerundet") == true)
    }

    /// The other device still has an entry that was deleted before the switch.
    @Test(arguments: [true, false])
    func migrationAsksBeforeUploadingEntriesOnlyThisDeviceHas(upload: Bool) async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        try first.fill()
        try await first.sync()

        // The same area with the same IDs, as the iCloud sharing leaves it.
        let second = try FakeDevice(server: server)
        let original = try #require(first.all(BudgetGroup.self).first)
        let group = BudgetGroup(name: original.name)
        group.id = original.id
        second.context.insert(group)
        second.context.insert(Transaction(title: "Alt", amount: 12, group: group))
        let model = assistant(for: second, defaults: emptyDefaults())

        await run(model)
        guard case .review(let entries) = model.step else {
            Issue.record("expected a question, got \(model.step)")
            return
        }
        #expect(entries.map(\.title) == ["Buchung: Alt (Haushalt)"])

        await model.resolve(upload: upload)
        guard case .done = model.step else {
            Issue.record("expected success, got \(model.step)")
            return
        }
        #expect(try second.all(Transaction.self).count == 2)
        #expect(server.tables[.transactions]?.count == (upload ? 2 : 1))

        // A later sync must not send a held entry after all.
        try await second.sync()
        #expect(server.tables[.transactions]?.count == (upload ? 2 : 1))
    }

    /// Both devices booked the same rent themselves, and one has an old entry.
    private func sharedAreaWithDuplicates(on server: FakeSyncServer) async throws -> (first: FakeDevice, second: FakeDevice, cost: UUID) {
        let first = try FakeDevice(server: server)
        try first.fill()
        let group = try #require(first.all(BudgetGroup.self).first)
        let cost = try #require(first.all(FixedCost.self).first)
        let due = Calendar.current.startOfDay(for: .now)
        func booking(in area: BudgetGroup) -> Transaction {
            let value = Transaction(title: "Miete", amount: 800, date: due, group: area)
            value.fixedCostID = cost.id
            value.fixedCostOccurrenceDate = due
            value.fixedCostBookingAutomatic = true
            return value
        }
        first.context.insert(booking(in: group))
        try await first.sync()

        let second = try FakeDevice(server: server)
        let copy = BudgetGroup(name: group.name)
        copy.id = group.id
        second.context.insert(copy)
        second.context.insert(booking(in: copy))
        second.context.insert(Transaction(title: "Test", amount: 855, group: copy))
        try second.context.save()
        return (first, second, cost.id)
    }

    @Test func migrationRemovesDuplicateBookingsAndOnRequestTheRest() async throws {
        let server = FakeSyncServer()
        let shared = try await sharedAreaWithDuplicates(on: server)
        let onServer = server.tables[.transactions]?.count
        let model = assistant(for: shared.second, defaults: emptyDefaults())
        model.situation = .invited

        await run(model)
        await model.skipJoin()
        guard case .review(let entries) = model.step else {
            Issue.record("expected a question, got \(model.step)")
            return
        }
        #expect(entries.map(\.title) == ["Buchung: Test (Haushalt)"])
        #expect(entries.first?.amount == 855)
        #expect(model.duplicateCount == 1)
        // Nothing is removed before the transfer is verified.
        #expect(try shared.second.all(Transaction.self).count == 2)

        await model.resolve(upload: false)
        guard case .done(let counts) = model.step else {
            Issue.record("expected success, got \(model.step)")
            return
        }
        #expect(counts.removed == 2)
        #expect(try shared.second.all(Transaction.self).map(\.id).sorted { $0.uuidString < $1.uuidString }
            == shared.first.all(Transaction.self).map(\.id).sorted { $0.uuidString < $1.uuidString })
        #expect(try shared.second.all(FixedCost.self).first?.skippedOccurrences == "")
        #expect(shared.second.state.held?.isEmpty == true)

        // Removing here must not remove or add anything in the account.
        try await shared.second.sync()
        #expect(server.tables[.transactions]?.count == onServer)
    }

    @Test func migrationStillRemovesDuplicatesAfterAFailedTransfer() async throws {
        let server = FakeSyncServer()
        let shared = try await sharedAreaWithDuplicates(on: server)
        // Something new in the same area, so there is an upload that can fail.
        let area = try #require(shared.second.all(BudgetGroup.self).first)
        shared.second.context.insert(Budget(name: "Neu", group: area))
        let model = assistant(for: shared.second, defaults: emptyDefaults())
        model.situation = .invited
        server.failUploadsOf = .budgets

        await run(model)
        await model.skipJoin()
        await model.resolve(upload: true)
        guard case .failed = model.step else {
            Issue.record("expected a failure, got \(model.step)")
            return
        }
        #expect(try shared.second.all(Transaction.self).contains { $0.fixedCostID == shared.cost })
        let before = try shared.second.all(Transaction.self).count

        server.failUploadsOf = nil
        model.retry()
        await model.backUpAndCheck()
        await model.skipJoin()
        if case .review = model.step { await model.resolve(upload: true) }
        guard case .done(let counts) = model.step else {
            Issue.record("expected success, got \(model.step)")
            return
        }
        #expect(counts.removed == 1)
        #expect(try shared.second.all(Transaction.self).count <= before)
        #expect(try shared.second.all(Transaction.self).filter { $0.title == "Miete" }.count == 1)
    }

    @Test func invitedPersonJoinsBeforeAnythingIsSent() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        var joined: [String] = []
        let model = assistant(for: device, defaults: emptyDefaults()) { code in
            #expect(server.uploads == 0)
            joined.append(code)
        }
        model.situation = .invited

        await run(model)
        #expect(model.step == .join)
        await model.join(code: "ABCD")

        #expect(joined == ["ABCD"])
        guard case .done = model.step else {
            Issue.record("expected success, got \(model.step)")
            return
        }
    }

    @Test func migrationNoticeAppearsOnceAndAgainBeforeTheDeadline() {
        let now = Date.now
        let soon = now.addingTimeInterval(24 * 60 * 60)
        let later = now.addingTimeInterval(6 * 24 * 60 * 60)
        func page(_ stage: SwitchStage, done: Bool = false, intro: Bool, reminder: Bool = false, deadline: Date?) -> SwitchPage? {
            stage.page(completed: done, introSeen: intro, reminderSeen: reminder, deadline: deadline, now: now)
        }

        #expect(page(.off, intro: false, deadline: nil) == nil)
        #expect(page(.announcement, intro: false, deadline: nil) == .intro)
        #expect(page(.transition, done: true, intro: false, deadline: soon) == nil)
        #expect(page(.transition, intro: true, deadline: later) == nil)
        #expect(page(.transition, intro: true, deadline: soon) == .reminder)
        #expect(page(.transition, intro: true, reminder: true, deadline: soon) == nil)
        #expect(!SwitchStage.announcement.offersAssistant)
        #expect(SwitchStage.completion.offersAssistant)
    }
    @Test func aSwitchIsRememberedForAnEmptyDeviceOnly() throws {
        let name = "SwitchMemory-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var noted = false
        let marker = SwitchMarker(isSet: { noted }, set: { noted = true })

        // Never switched: nothing happens.
        SwitchMemory.prepare(storeExists: false, defaults: defaults, marker: marker)
        #expect(!noted && !SwitchStage.isICloudEnded(defaults))

        // A switched install leaves the note.
        defaults.set(true, forKey: SwitchStage.completedKey)
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(noted)

        // Another device with its own data keeps iCloud.
        defaults.removePersistentDomain(forName: name)
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(!SwitchStage.isICloudEnded(defaults))

        // Reinstalled or new: no iCloud, data from the account.
        SwitchMemory.prepare(storeExists: false, defaults: defaults, marker: marker)
        #expect(SwitchStage.isICloudEnded(defaults))
        #expect(defaults.bool(forKey: SwitchMemory.restorePendingKey))
        #expect(!defaults.bool(forKey: SwitchStage.completedKey))
    }

    @Test func aNewUserStartsWithTheAccountOnly() throws {
        let name = "NewUser-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var noted = false
        let marker = SwitchMarker(isSet: { noted }, set: { noted = true })

        // Existing data in iCloud: the transition stays.
        SwitchMemory.prepare(storeExists: false, defaults: defaults, marker: marker, iCloudAnswer: { .has })
        #expect(!SwitchStage.isICloudEnded(defaults) && !SwitchStage.isAccountOnly(defaults))

        // An install that already has its data is never new.
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker, iCloudAnswer: { .none })
        #expect(!SwitchStage.isICloudEnded(defaults))

        // Nothing in iCloud, nothing here: no iCloud, no transition, no note yet.
        SwitchMemory.prepare(storeExists: false, defaults: defaults, marker: marker, iCloudAnswer: { .none })
        #expect(SwitchStage.isAccountOnly(defaults) && SwitchStage.isICloudEnded(defaults))
        #expect(!SwitchStage.isSwitchedFromICloud(defaults) && !noted)
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey))
        #expect(SwitchStage.transition.page(
            completed: false, introSeen: false, reminderSeen: false, deadline: nil,
            accountOnly: true
        ) == nil)
        #expect(AccountSwitchHint(
            stage: .transition, completed: false, iCloudEnded: false,
            waitsForRestart: false, isSignedOut: false, accountOnly: true
        ) == .none)

        // Later launches keep the note out, too.
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(!noted)

        // The first sign-in makes it like a switched install.
        SwitchStage.adoptAccountIfNew(defaults)
        #expect(defaults.bool(forKey: SwitchStage.completedKey))
    }

    @Test func anInstallWithDataButNoICloudAccountStartsWithTheAccountOnly() throws {
        let name = "NoICloud-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let marker = SwitchMarker(isSet: { false }, set: {})

        // An iCloud account keeps the transition for whoever has data.
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker, hasICloudAccount: { true })
        #expect(!SwitchStage.isICloudEnded(defaults))

        // No clear reply: nothing changes.
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker, hasICloudAccount: { nil })
        #expect(!SwitchStage.isICloudEnded(defaults))

        // No iCloud account: nothing to bring over, so no transition page.
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker, hasICloudAccount: { false })
        #expect(SwitchStage.isAccountOnly(defaults))
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey))
        #expect(SwitchStage.transition.page(
            completed: false, introSeen: false, reminderSeen: false, deadline: nil,
            accountOnly: SwitchStage.isAccountOnly(defaults)
        ) == nil)

        // Someone who has switched is not asked at all.
        let other = "Switched-\(UUID().uuidString)"
        let done = try #require(UserDefaults(suiteName: other))
        defer { done.removePersistentDomain(forName: other) }
        done.set(true, forKey: SwitchStage.completedKey)
        var asked = false
        SwitchMemory.prepare(storeExists: true, defaults: done, marker: marker, hasICloudAccount: { asked = true; return false })
        #expect(!asked && !SwitchStage.isAccountOnly(done))
    }

    @Test func localDataOfADeviceWithoutICloudGoesIntoTheAccountAndNothingIsRemoved() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        let counts = (try device.all(Transaction.self).count, try device.all(BudgetGroup.self).count)
        #expect(counts.0 > 0)

        // First sync of an account-only device that already holds data.
        let report = try await device.sync()
        #expect(report.problems.isEmpty)
        #expect(server.tables[.transactions]?.count == counts.0)
        #expect(try device.all(Transaction.self).count == counts.0)
        #expect(try device.all(BudgetGroup.self).count == counts.1)

        // A second run changes nothing, neither here nor on the server.
        let again = try await device.sync()
        #expect(again.problems.isEmpty)
        #expect(server.tables[.transactions]?.count == counts.0)
        #expect(try device.all(Transaction.self).count == counts.0)
    }

    @Test func areaContentsUseTheRightSingular() {
        #expect(ContentsCount.summary(transactions: 1, budgets: 0, fixedCosts: 0, savingsGoals: 1)
            == "1 Buchung, 0 Budgets, 0 Fixkosten, 1 Sparziel")
        #expect(ContentsCount.summary(transactions: 2, budgets: 1, fixedCosts: 3, savingsGoals: 2)
            == "2 Buchungen, 1 Budget, 3 Fixkosten, 2 Sparziele")
    }

    @Test func anUnclearICloudAnswerIsNotRemembered() throws {
        let name = "NoAnswer-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let marker = SwitchMarker(isSet: { false }, set: {})

        // Timeout or error: not a new user, but asked again.
        SwitchMemory.prepare(storeExists: false, defaults: defaults, marker: marker, iCloudAnswer: { .unknown })
        #expect(!SwitchStage.isAccountOnly(defaults))
        #expect(defaults.bool(forKey: SwitchMemory.iCloudCheckPendingKey))

        // Still no answer on the next launch: still open.
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker, iCloudAnswer: { .unknown })
        #expect(!SwitchStage.isAccountOnly(defaults))
        #expect(defaults.bool(forKey: SwitchMemory.iCloudCheckPendingKey))

        // A clear answer later decides.
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker, iCloudAnswer: { .none })
        #expect(SwitchStage.isAccountOnly(defaults))
        #expect(!defaults.bool(forKey: SwitchMemory.iCloudCheckPendingKey))

        // Data in iCloud ends the question without a new user.
        let other = "HasData-\(UUID().uuidString)"
        let more = try #require(UserDefaults(suiteName: other))
        defer { more.removePersistentDomain(forName: other) }
        SwitchMemory.prepare(storeExists: false, defaults: more, marker: marker, iCloudAnswer: { .unknown })
        SwitchMemory.prepare(storeExists: true, defaults: more, marker: marker, iCloudAnswer: { .has })
        #expect(!SwitchStage.isAccountOnly(more) && !more.bool(forKey: SwitchMemory.iCloudCheckPendingKey))
    }

    @Test func restoreFillsAnEmptyDeviceFromTheAccount() async throws {
        let name = "Restore-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: SwitchMemory.restorePendingKey)
        let server = FakeSyncServer()
        let empty = try FakeDevice(server: server)

        func restore(_ device: FakeDevice) async throws -> AccountRestore.Outcome {
            try await AccountRestore.run(
                context: device.context, backend: server,
                loadState: { device.state }, saveState: { device.state = $0 },
                defaults: defaults
            )
        }
        #expect(try await restore(empty) == .empty)
        #expect(defaults.bool(forKey: SwitchMemory.restorePendingKey))

        let old = try FakeDevice(server: server)
        try old.fill()
        try await old.sync()
        let uploads = server.uploads

        #expect(try await restore(empty) == .restored)
        #expect(try empty.all(Transaction.self).count == 1)
        #expect(try empty.all(BudgetGroup.self).count == 1)
        #expect(server.uploads == uploads)
        #expect(defaults.bool(forKey: SwitchStage.completedKey))
        #expect(!defaults.bool(forKey: SwitchMemory.restorePendingKey))
    }

    /// Signing out leaves the flags alone; deleting the account must not bring
    /// iCloud back either.
    @Test func iCloudStaysOffAfterTheAccountIsGone() throws {
        let name = "iCloudEnded-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(!SwitchStage.isICloudEnded(defaults))

        SwitchStage.markCompleted(defaults)
        SwitchStage.forgetAccount(defaults)
        #expect(SwitchStage.isICloudEnded(defaults))
        #expect(!defaults.bool(forKey: SwitchStage.completedKey))

        // A switch from before the second key existed.
        defaults.removePersistentDomain(forName: name)
        defaults.set(true, forKey: SwitchStage.completedKey)
        SwitchStage.forgetAccount(defaults)
        #expect(SwitchStage.isICloudEnded(defaults))

        // Deleting an account that never switched changes nothing.
        defaults.removePersistentDomain(forName: name)
        SwitchStage.forgetAccount(defaults)
        #expect(!SwitchStage.isICloudEnded(defaults))
    }

}
#endif
