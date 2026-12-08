import Foundation
import StoreKit
import SwiftData
import Testing
@testable import ElyraBudget

/// The app's side of the Pro check on the server: what a paused area does to
/// the sync, the notices, reporting purchases and invitations.
@MainActor
extension ElyraBudgetTests {
    private struct SharedHousehold {
        let server: FakeSyncServer
        let device: FakeDevice
        let group: BudgetGroup
        let key: String
    }

    private func sharedHousehold() async throws -> SharedHousehold {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        try await device.sync()
        let group = try #require(device.all(BudgetGroup.self).first)
        return SharedHousehold(server: server, device: device, group: group, key: SyncFormat.key(group.id))
    }

    private func transaction(_ title: String, on device: FakeDevice) throws -> ElyraBudget.Transaction {
        try #require(device.all(ElyraBudget.Transaction.self).first { $0.title == title })
    }

    private func deletedOnServer(_ id: UUID, _ server: FakeSyncServer) -> Bool {
        server.tables[.transactions]?[SyncFormat.key(id)]?.isDeleted == true
    }

    // MARK: - Sync

    @Test func pausedAreaIsLeftAloneAndCaughtUpLater() async throws {
        let home = try await sharedHousehold()
        let second = try FakeDevice(server: home.server)
        try await second.sync()
        let other = BudgetGroup(name: "Eigenes")
        home.device.context.insert(other)
        try await home.device.sync()
        let before = try #require(home.device.state.households[home.key])
        // The owner goes on changing the area while it is paused for us.
        try transaction("Einkauf", on: second).title = "Wocheneinkauf"
        try await second.sync()

        home.server.paused = [home.key]
        home.device.context.insert(ElyraBudget.Transaction(title: "Kino", amount: 12, group: home.group))
        other.name = "Meins"
        let report = try await home.device.sync()

        #expect(report.problems.isEmpty)
        #expect(Array(report.pausedAreas.keys) == [home.group.id])
        #expect(report.lostAreas.isEmpty)
        let during = try #require(home.device.state.households[home.key])
        #expect(during.cursor == before.cursor)
        #expect(during.fingerprints == before.fingerprints)
        #expect(Set(try home.device.all(ElyraBudget.Transaction.self).map(\.title)) == ["Einkauf", "Kino"])
        // The other area goes on as usual.
        #expect(home.server.tables[.households]?[SyncFormat.key(other.id)]?.string("name") == "Meins")
        #expect(home.server.tables[.transactions]?.count == 1)

        home.server.paused = []
        let after = try await home.device.sync()
        #expect(after.problems.isEmpty && after.pausedAreas.isEmpty)
        #expect(home.server.tables[.transactions]?.count == 2)
        #expect(Set(try home.device.all(ElyraBudget.Transaction.self).map(\.title)) == ["Wocheneinkauf", "Kino"])
    }

    @Test func deletionInAPausedAreaIsNotCountedAsSent() async throws {
        let home = try await sharedHousehold()
        let entry = try transaction("Einkauf", on: home.device)
        let id = entry.id
        home.server.paused = [home.key]
        home.device.context.delete(entry)
        let fingerprints = home.device.state.households[home.key]?.fingerprints

        let report = try await home.device.sync()
        #expect(report.problems.isEmpty && report.deletedRemotely == 0)
        #expect(home.device.state.households[home.key]?.fingerprints == fingerprints)
        #expect(!deletedOnServer(id, home.server))

        home.server.paused = []
        try await home.device.sync()
        #expect(deletedOnServer(id, home.server))
        #expect(try home.device.all(ElyraBudget.Transaction.self).isEmpty)
    }

    @Test func pauseBeginningDuringADeletionKeepsIt() async throws {
        let home = try await sharedHousehold()
        let entry = try transaction("Einkauf", on: home.device)
        let id = entry.id
        home.device.context.delete(entry)
        // The server takes the request and changes nothing.
        home.server.beforeDeletion = { home.server.paused = [home.key] }

        let report = try await home.device.sync()
        #expect(report.problems.isEmpty)
        #expect(report.pausedAreas[home.group.id] != nil)
        #expect(home.device.state.households[home.key]?.fingerprints["transactions/\(SyncFormat.key(id))"] != nil)

        home.server.paused = []
        try await home.device.sync()
        #expect(deletedOnServer(id, home.server))
    }

    @Test func pauseBeginningDuringADownloadKeepsTheCounter() async throws {
        let home = try await sharedHousehold()
        let second = try FakeDevice(server: home.server)
        try await second.sync()
        try transaction("Einkauf", on: second).title = "Wocheneinkauf"
        try await second.sync()
        let cursor = home.device.state.households[home.key]?.cursor
        home.server.duringDownload = { home.server.paused = [home.key] }

        let report = try await home.device.sync()
        #expect(report.problems.isEmpty)
        #expect(home.device.state.households[home.key]?.cursor == cursor)

        home.server.paused = []
        try await home.device.sync()
        #expect(try home.device.all(ElyraBudget.Transaction.self).map(\.title) == ["Wocheneinkauf"])
    }

    @Test func refusalWhileTheAccountMaySyncStaysAnError() async throws {
        let home = try await sharedHousehold()
        home.server.refusing = [home.key]
        try transaction("Einkauf", on: home.device).title = "Anders"

        let report = try await home.device.sync()
        #expect(report.pausedAreas.isEmpty)
        #expect(report.problems == ["„Haushalt“: Dafür fehlt die Berechtigung."])
    }

    @Test func receiptRefusedByAPauseIsNotGivenUp() async throws {
        let home = try await sharedHousehold()
        let entry = try transaction("Einkauf", on: home.device)
        entry.receiptData = Data([0xFF, 0xD8, 0x01])
        entry.receiptFilename = "beleg.jpg"
        home.server.beforeReceipt = { home.server.paused = [home.key] }

        let report = try await home.device.sync()
        #expect(report.problems.isEmpty && report.skippedReceipts == 0)
        #expect(home.device.state.households[home.key]?.unsendable?.isEmpty != false)

        home.server.paused = []
        try await home.device.sync()
        #expect(home.server.files.count == 1)
    }

    @Test func manyDeletionsInAPausedAreaAreNotHeldBack() async throws {
        let home = try await sharedHousehold()
        for number in 0..<30 {
            home.device.context.insert(ElyraBudget.Transaction(title: "Eintrag \(number)", amount: 1, group: home.group))
        }
        try await home.device.sync()
        for entry in try home.device.all(ElyraBudget.Transaction.self) { home.device.context.delete(entry) }
        home.server.paused = [home.key]

        let report = try await home.device.sync()
        #expect(report.heldDeletions.isEmpty && report.problems.isEmpty)
    }

    @Test func newDeviceSkipsAPausedAreaWithoutFailing() async throws {
        let home = try await sharedHousehold()
        let second = try FakeDevice(server: home.server)
        let own = BudgetGroup.personal()
        second.context.insert(own)
        home.server.paused = [home.key]

        let report = try await second.sync()
        #expect(report.problems.isEmpty)
        #expect(second.state.households[home.key] == nil)
        #expect(try second.all(BudgetGroup.self).map(\.id) == [own.id])

        home.server.paused = []
        try await second.sync()
        #expect(try second.all(ElyraBudget.Transaction.self).map(\.title) == ["Einkauf"])
    }

    // MARK: - Status and notices

    @Test func sharingStatusReadsTheServersRow() throws {
        let row: SyncRow = [
            "state": .string("grace"), "shared": .bool(true), "enforced": .bool(true),
            "can_sync": .bool(true), "open_until": .string("2026-12-15T10:00:00.123456+00:00"),
            "days_left": .int(7), "pro_until": .string("infinity"), "my_pro_until": .null
        ]
        let status = try #require(SharingStatus(row: row))
        #expect(status.state == .grace && status.daysLeft == 7)
        #expect(status.openUntil != nil)
        #expect(status.proUntil == .distantFuture)
        #expect(status.myProUntil == nil)
        #expect(status.refusesInvitations())
        #expect(SharingStatus(row: ["state": .string("grace")]) == nil)
    }

    @Test func nothingIsShownWhileTheServerDoesNotEnforce() {
        for state in [SharingStatus.State.active, .grace, .paused] {
            let status = SharingStatus(state: state, enforced: false, daysLeft: 3)
            #expect(SharingNotice.of(status, wasPaused: true) == nil)
            #expect(!status.refusesInvitations())
        }
        #expect(SharingNotice.of(SharingStatus(state: .paused, shared: false), wasPaused: false) == nil)
        #expect(SharingNotice.of(SharingStatus(state: .active), wasPaused: false) == nil)
        #expect(SharingNotice.of(SharingStatus(state: .paused, canSync: false), wasPaused: false) == .paused(canSync: false))
        #expect(SharingNotice.of(SharingStatus(state: .active), wasPaused: true) == .resumed)
    }

    @MainActor private final class SharingServer {
        let account = UUID()
        let household = UUID()
        var status = SharingStatus(state: .grace, daysLeft: 7)
        var requests = 0
        var time = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private func store(_ server: SharingServer, defaults: UserDefaults) -> SharingStatusStore {
        SharingStatusStore(
            account: { server.account },
            sharedHouseholds: { [server.household] },
            status: { _ in
                server.requests += 1
                return server.status
            },
            defaults: defaults,
            now: { server.time }
        )
    }

    @Test func graceIsToldAtTheStartAndOnceMore() async throws {
        let server = SharingServer()
        let defaults = try #require(UserDefaults(suiteName: "sharing-\(UUID().uuidString)"))
        let store = store(server, defaults: defaults)
        await store.refresh()
        #expect(store.overviewNotice(for: server.household) == .grace(daysLeft: 7, hadPro: false))
        store.dismiss(server.household)
        #expect(store.overviewNotice(for: server.household) == nil)
        // The area's page keeps saying it.
        #expect(store.notice(for: server.household) != nil)

        server.status.daysLeft = 3
        await store.refresh(force: true)
        #expect(store.overviewNotice(for: server.household) == nil)
        server.status.daysLeft = 2
        await store.refresh(force: true)
        #expect(store.overviewNotice(for: server.household) == .grace(daysLeft: 2, hadPro: false))
        store.dismiss(server.household)
        #expect(store.overviewNotice(for: server.household) == nil)
    }

    @Test func goingOnAgainIsToldOnceAndSurvivesARestart() async throws {
        let server = SharingServer()
        let defaults = try #require(UserDefaults(suiteName: "sharing-\(UUID().uuidString)"))
        server.status = SharingStatus(state: .paused, canSync: false)
        let first = store(server, defaults: defaults)
        await first.refresh()
        #expect(first.notice(for: server.household) == .paused(canSync: false))
        #expect(first.overviewNotice(for: server.household) == nil)

        server.status = SharingStatus(state: .active)
        let later = store(server, defaults: defaults)
        await later.refresh()
        #expect(later.overviewNotice(for: server.household) == .resumed)
        later.dismiss(server.household)
        #expect(later.notice(for: server.household) == nil)
    }

    @Test func switchingTheLockOffDoesNotSayThatSharingGoesOn() async throws {
        let server = SharingServer()
        let defaults = try #require(UserDefaults(suiteName: "sharing-\(UUID().uuidString)"))
        server.status = SharingStatus(state: .paused, canSync: false)
        let store = store(server, defaults: defaults)
        await store.refresh()
        server.status = SharingStatus(state: .active, enforced: false)
        await store.refresh(force: true)
        server.status = SharingStatus(state: .active)
        await store.refresh(force: true)
        #expect(store.notice(for: server.household) == nil)
    }

    @Test func sharingStatusIsAskedOnlyNowAndThen() async throws {
        let server = SharingServer()
        let defaults = try #require(UserDefaults(suiteName: "sharing-\(UUID().uuidString)"))
        server.status = SharingStatus(state: .active, enforced: false)
        let store = store(server, defaults: defaults)
        await store.refresh()
        await store.refresh()
        #expect(server.requests == 1)
        server.time = server.time.addingTimeInterval(3_601)
        await store.refresh()
        #expect(server.requests == 2)
        // A sync that got into a paused area again asks at once.
        store.note([server.household: SharingStatus(state: .paused, canSync: false)])
        await store.refresh()
        #expect(server.requests == 2)
        store.note([:])
        await store.refresh()
        #expect(server.requests == 3)
    }

    @Test func leavingWarnsOnlyInAPause() {
        let plain = AccountSharingText.leaving("Haushalt", status: nil)
        #expect(AccountSharingText.leaving("Haushalt", status: SharingStatus(state: .paused)) == plain)
        #expect(AccountSharingText.leaving("Haushalt", status: SharingStatus(state: .paused, enforced: false, canSync: false)) == plain)
        #expect(AccountSharingText.leaving("Haushalt", status: SharingStatus(state: .paused, canSync: false)) != plain)
    }

    // MARK: - Purchases

    @Test func purchaseCarriesTheAccountOnlyWhenSignedIn() {
        let account = UUID()
        #expect(ProAccessManager.purchaseOptions(account: nil).isEmpty)
        #expect(ProAccessManager.purchaseOptions(account: account) == [.appAccountToken(account)])
    }

    @MainActor private final class LinkServer {
        var account: UUID? = UUID()
        var purchases = [SignedPurchase(jws: "a.b.c", key: "1")]
        var sent: [[String]] = []
        var fails = false
        var linked = 0
        struct Unreachable: Error {}
    }

    private func linker(_ server: LinkServer) -> PurchaseLinker {
        PurchaseLinker(
            account: { server.account },
            purchases: { server.purchases },
            send: { transactions in
                if server.fails { throw LinkServer.Unreachable() }
                server.sent.append(transactions)
            },
            linked: { server.linked += 1 }
        )
    }

    @Test func purchasesAreSentOnlySignedInAndOnlyWhenNeeded() async {
        let server = LinkServer()
        let linker = linker(server)
        let account = server.account
        server.account = nil
        await linker.link(force: true)
        #expect(server.sent.isEmpty)

        server.account = account
        await linker.link()
        await linker.link()
        #expect(server.sent == [["a.b.c"]])
        // The same purchase signed anew is nothing new.
        server.purchases = [SignedPurchase(jws: "d.e.f", key: "1")]
        await linker.link()
        #expect(server.sent.count == 1)
        // After a purchase or restore it goes again.
        await linker.link(force: true)
        #expect(server.sent.count == 2)
        // A renewal, another account, a new sign-in.
        server.purchases = [SignedPurchase(jws: "g.h.i", key: "2")]
        await linker.link()
        server.account = UUID()
        await linker.link()
        linker.forget()
        await linker.link()
        #expect(server.sent.count == 5)
        #expect(server.linked == 5)
    }

    @Test func failedLinkIsTriedAgainLater() async {
        let server = LinkServer()
        let linker = linker(server)
        server.fails = true
        await linker.link()
        #expect(server.linked == 0)
        server.fails = false
        await linker.link()
        #expect(server.sent.count == 1)
    }

    @Test func nothingIsSentWithoutAPurchaseAndNeverMoreThanTheServerTakes() async {
        let server = LinkServer()
        let linker = linker(server)
        server.purchases = []
        await linker.link(force: true)
        #expect(server.sent.isEmpty)
        server.purchases = (0..<12).map { SignedPurchase(jws: "\($0)", key: "\($0)") }
        await linker.link()
        #expect(server.sent.first?.count == PurchaseLinker.limit)
    }

    // MARK: - Invitations

    @Test func refusedInvitationLeadsToProOnlyForLackOfPro() async throws {
        let refusal = SyncError.accessRefused("new row violates row-level security policy")
        let lacking = SharingStatus(state: .active, shared: false)
        var tries = 0
        var linked = 0

        // Still refused after reporting the purchases: the Pro page.
        let none = try await HouseholdInvitation.unlessProIsNeeded(
            create: { tries += 1; throw refusal },
            status: { lacking },
            link: { linked += 1 }
        )
        #expect(none == nil && tries == 2 && linked == 1)

        // The purchase had not reached the server yet.
        tries = 0
        let code = try await HouseholdInvitation.unlessProIsNeeded(
            create: {
                tries += 1
                if tries == 1 { throw refusal }
                return "CODE"
            },
            status: { lacking },
            link: {}
        )
        #expect(code == "CODE")

        // Refused for another reason: the error as before.
        for status in [SharingStatus(state: .active, enforced: false),
                       SharingStatus(state: .active, myProUntil: .distantFuture), nil] {
            await #expect(throws: refusal) {
                try await HouseholdInvitation.unlessProIsNeeded(
                    create: { throw refusal }, status: { status }, link: {}
                )
            }
        }
        #expect(AccountSharingText.problem(refusal.localizedDescription) == "Einladen kann nur, wer den Bereich verwaltet.")
    }
}
