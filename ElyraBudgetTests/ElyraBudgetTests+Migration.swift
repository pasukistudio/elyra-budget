import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
@MainActor
extension ElyraBudgetTests {
    @Test func aSwitchIsRememberedForAnEmptyDeviceOnly() throws {
        let name = "SwitchMemory-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var noted = false
        let marker = SwitchMarker(isSet: { noted }, set: { noted = true })

        // Never switched, no note: a new user, with the account only.
        SwitchMemory.prepare(storeExists: false, defaults: defaults, marker: marker)
        #expect(!noted && AccountState.isAccountOnly(defaults))
        defaults.removePersistentDomain(forName: name)

        // A switched install leaves the note.
        defaults.set(true, forKey: AccountState.completedKey)
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(noted)

        // Another device with its own data: the data goes into the account
        // with the first sign-in.
        defaults.removePersistentDomain(forName: name)
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(AccountState.isAccountOnly(defaults) && !AccountState.hasUsedAccount(defaults))
        #expect(!defaults.bool(forKey: SwitchMemory.restorePendingKey))
        defaults.removePersistentDomain(forName: name)

        // Reinstalled or new: the data comes from the account.
        SwitchMemory.prepare(storeExists: false, defaults: defaults, marker: marker)
        #expect(AccountState.hasUsedAccount(defaults))
        #expect(defaults.bool(forKey: SwitchMemory.restorePendingKey))
        #expect(!defaults.bool(forKey: AccountState.completedKey))
    }

    @Test func everyInstallStartsWithTheAccountOnlyAndKeepsItsData() throws {
        let name = "NewUser-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var noted = false
        let marker = SwitchMarker(isSet: { noted }, set: { noted = true })

        // An install that already has its data: no note yet, and the account
        // syncs by itself once they sign in.
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(AccountState.isAccountOnly(defaults))
        #expect(!AccountState.hasUsedAccount(defaults) && !noted)
        #expect(defaults.bool(forKey: SyncCoordinator.automaticKey))

        // Later launches keep the note out, too.
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(!noted)

        // The first sign-in makes it like a switched install.
        AccountState.adoptAccountIfNew(defaults)
        #expect(defaults.bool(forKey: AccountState.completedKey))
    }

    @Test func localDataOfAnInstallWithoutAccountGoesIntoTheAccountAndNothingIsRemoved() async throws {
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

    @Test func theStoreIsCopiedOnceBeforeTheFirstLaunch() throws {
        let folder = URL.temporaryDirectory.appending(path: "Speicher-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = folder.appending(path: "ElyraBudget.store")
        try Data("eins".utf8).write(to: store)
        try Data("wal".utf8).write(to: URL(fileURLWithPath: store.path + "-wal"))
        let backup = folder.appending(path: "Sicherungen")
        let name = "Snapshot-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(StoreSnapshot.backUpOnce(store: store, to: backup, defaults: defaults))
        let copy = backup.appending(path: StoreSnapshot.folderName)
        #expect(try Data(contentsOf: copy.appending(path: "ElyraBudget.store")) == Data("eins".utf8))
        #expect(try Data(contentsOf: copy.appending(path: "ElyraBudget.store-wal")) == Data("wal".utf8))
        #expect(!FileManager.default.fileExists(atPath: copy.appending(path: "ElyraBudget.store-shm").path))

        // Only once: a later change of the store does not overwrite the copy.
        try Data("zwei".utf8).write(to: store)
        #expect(!StoreSnapshot.backUpOnce(store: store, to: backup, defaults: defaults))
        #expect(try Data(contentsOf: copy.appending(path: "ElyraBudget.store")) == Data("eins".utf8))
    }

    @Test func withoutAStoreThereIsNothingToCopy() throws {
        let name = "SnapshotNone-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let missing = URL.temporaryDirectory.appending(path: "gibt-es-nicht-\(UUID().uuidString).store")
        #expect(!StoreSnapshot.backUpOnce(store: missing, to: URL.temporaryDirectory, defaults: defaults))
        #expect(defaults.bool(forKey: StoreSnapshot.doneKey))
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
        #expect(defaults.bool(forKey: AccountState.completedKey))
        #expect(!defaults.bool(forKey: SwitchMemory.restorePendingKey))
    }

    /// Signing out leaves the flags alone; deleting the account keeps the note
    /// that this install used one.
    @Test func theNoteOfAnEarlierAccountStaysAfterTheAccountIsGone() throws {
        let name = "AccountGone-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(!AccountState.hasUsedAccount(defaults))

        AccountState.markCompleted(defaults)
        AccountState.forgetAccount(defaults)
        #expect(AccountState.hasUsedAccount(defaults))
        #expect(!defaults.bool(forKey: AccountState.completedKey))

        // A switch from before the second key existed.
        defaults.removePersistentDomain(forName: name)
        defaults.set(true, forKey: AccountState.completedKey)
        AccountState.forgetAccount(defaults)
        #expect(AccountState.hasUsedAccount(defaults))

        // Deleting an account that never switched changes nothing.
        defaults.removePersistentDomain(forName: name)
        AccountState.forgetAccount(defaults)
        #expect(!AccountState.hasUsedAccount(defaults))
    }
}
#endif
