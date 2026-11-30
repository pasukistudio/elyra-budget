import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if DEBUG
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
        device.context.insert(Transaction(title: "Ohne Bereich", amount: 5))
        let model = assistant(for: device, defaults: emptyDefaults())

        await run(model)

        #expect(model.step == .failed(["1 Buchungen ohne Bereich"]))
        #expect(server.uploads == 0)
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
}
#endif
