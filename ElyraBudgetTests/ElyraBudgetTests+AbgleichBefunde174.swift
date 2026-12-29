import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    // MARK: - Leaving an area (#496)

    private func twoAreas() async throws -> (FakeSyncServer, FakeDevice, UUID, UUID) {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        let other = BudgetGroup(name: "Verein")
        device.context.insert(other)
        try await device.sync()
        let first = try #require(device.all(BudgetGroup.self).first { $0.name == "Haushalt" })
        first.name = "Zuhause"
        other.name = "Sport"
        return (server, device, first.id, other.id)
    }

    @Test func aRefusedAreaIsReportedAsNotSent() async throws {
        let (server, device, refused, fine) = try await twoAreas()
        server.refusing = [SyncFormat.key(refused)]
        let report = try await device.sync()
        #expect(report.failedAreas == [refused])
        #expect(server.tables[.households]?[SyncFormat.key(fine)]?.string("name") == "Sport")

        server.refusing = []
        #expect(try await device.sync().failedAreas.isEmpty)
    }

    /// A member must be able to leave an area whose sharing is paused.
    @Test func aPausedAreaDoesNotCountAsFailed() async throws {
        let (server, device, paused, _) = try await twoAreas()
        server.paused = [SyncFormat.key(paused)]
        let report = try await device.sync()
        #expect(report.pausedAreas.keys.contains(paused))
        #expect(report.failedAreas.isEmpty)
    }

    @Test func heldDeletionsAreReportedAsNotSent() async throws {
        let server = FakeSyncServer()
        let device = try FakeDevice(server: server)
        try device.fill()
        let group = try #require(device.all(BudgetGroup.self).first)
        for number in 0..<30 {
            device.context.insert(Transaction(title: "\(number)", amount: 1, group: group))
        }
        try await device.sync()
        try device.all(Transaction.self).forEach(device.context.delete)
        let report = try await device.sync()
        #expect(report.heldDeletions.count == 1)
        #expect(report.failedAreas == [group.id])
    }

    // MARK: - Invitations (#497)

    /// Redeems with a remembered area; returns whether the code was used and
    /// whether the memory is still there.
    private func redeem(
        own: Bool, member: Bool, here: Bool
    ) async throws -> (error: InvitationError?, used: Bool, remembered: Bool) {
        let household = UUID()
        let store = SyncStateStore(user: UUID())
        defer { store.remove() }
        var state = SyncState()
        state.households[SyncFormat.key(household)] = SyncState.Household()
        try store.save(state)
        var used = false
        var failure: InvitationError?
        do {
            try await AccountService.redeem(
                ownArea: { own ? household : nil },
                memberships: { member ? [household] : [] },
                accept: { used = true; return household },
                isHere: { _ in here },
                memory: { store },
                coordinator: SyncCoordinator()
            )
        } catch let error as InvitationError {
            failure = error
        }
        return (failure, used, store.load().households[SyncFormat.key(household)] != nil)
    }

    @Test func theOwnInvitationIsNotUsedUp() async throws {
        let result = try await redeem(own: true, member: true, here: true)
        #expect(result.error == .ownInvitation)
        #expect(!result.used && result.remembered)
    }

    @Test func aMemberKeepsTheSyncMemory() async throws {
        let result = try await redeem(own: false, member: true, here: true)
        #expect(result.error == .alreadyMember)
        #expect(result.remembered)
    }

    /// Not on this device: the invitation brings the area back.
    @Test func aMemberWithoutTheAreaGetsItAnew() async throws {
        let member = try await redeem(own: false, member: true, here: false)
        #expect(member.error == nil && !member.remembered)
        let owner = try await redeem(own: true, member: true, here: false)
        #expect(owner.error == nil && !owner.used && !owner.remembered)
    }

    @Test func aFormerMemberGetsTheAreaAnew() async throws {
        let result = try await redeem(own: false, member: false, here: true)
        #expect(result.error == nil && result.used && !result.remembered)
    }

    // MARK: - Large downloads (#500)

    /// After the first page a row of it is changed: it gets a number past the
    /// range. No other row may be missed.
    @Test func aChangeBetweenTwoPagesHidesNoRow() async throws {
        var numbers = Dictionary(uniqueKeysWithValues: (1...7).map { ("row\($0)", $0) })
        let upTo = 7
        var requests = 0
        let rows = try await SupabaseSyncBackend.allRows(after: 0, pageSize: 3) { after in
            requests += 1
            if requests == 2 { numbers["row1"] = 8 }
            return numbers.filter { $0.value > after && $0.value <= upTo }
                .sorted { $0.value < $1.value }
                .prefix(3)
                .map { ["id": .string($0.key), "change_seq": .int($0.value)] }
        }
        #expect(rows.compactMap { $0.string("id") } == (1...7).map { "row\($0)" })
        #expect(requests == 3)
    }

    // MARK: - Calendars that count years differently (#508)

    @Test func otherCalendarsSendGregorianYears() throws {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let date = try #require(gregorian.date(from: DateComponents(year: 2026, month: 12, day: 23)))
        let household = UUID()
        for identifier in [Calendar.Identifier.buddhist, .japanese] {
            var calendar = Calendar(identifier: identifier)
            calendar.timeZone = gregorian.timeZone
            #expect(SyncFormat.day(date, calendar: calendar) == .string("2026-12-23"))
            #expect(SyncFormat.date(fromDay: "2026-12-23", calendar: calendar) == date)
            #expect(SyncFormat.monthStart(date, calendar: calendar) == .string("2026-12-01"))
            #expect(
                SyncMapping.allocationID(household: household, month: date, calendar: calendar)
                    == SyncMapping.allocationID(household: household, month: date, calendar: gregorian)
            )
            // The month's budget is stored under the same month everywhere.
            #expect(AllocationMonthKey.monthKey(for: date, calendar: calendar) == "2026-12")
        }
    }
}

/// A backup from before the sign-in and the account (#539).
@MainActor
struct SicherungOhneKontoTests {
    /// The same way, but something was deleted in between: the backup brings
    /// it back, also into the account.
    @Test(arguments: [false, true])
    func itBringsBackWhatWasDeletedSince(connectionLost: Bool) async throws {
        let server = FakeSyncServer()
        let other = try FakeDevice(server: server)
        let account = BudgetGroup.personal()
        other.context.insert(account)
        other.context.insert(Transaction(title: "Konto", amount: 2, group: account))
        try await other.sync()

        let device = try FakeDevice(server: server)
        let local = BudgetGroup.personal()
        device.context.insert(local)
        device.context.insert(Transaction(title: "Gerät", amount: 1, group: local))
        try device.context.save()
        let data = try ElyraBudgetBackupService.exportData(from: device.context)
        try await device.sync()
        let item = try #require(device.all(Transaction.self).first { $0.title == "Gerät" })
        let id = item.id
        device.context.delete(item)
        try await device.sync()
        #expect(server.tables[.transactions]?[SyncFormat.key(id)]?.isDeleted == true)

        let areas = try SyncEngine.areaKeys(in: device.context)
        try ElyraBudgetBackupService.importData(data, into: device.context)
        device.state.noteImport(try SyncEngine.rowKeys(in: device.context), replacing: areas, at: device.clock)
        if connectionLost {
            var stored: SyncState?
            server.offlineWhen = {
                guard try device.all(BudgetGroup.self).map(\.id) == [account.id] else { return false }
                if stored == nil { stored = device.state }
                return true
            }
            _ = try? await device.sync()
            server.offlineWhen = nil
            device.state = try #require(stored)
        }
        let report = try await device.sync()
        try await device.sync()

        #expect(report.problems.isEmpty)
        #expect(try device.all(BudgetGroup.self).map(\.id) == [account.id])
        #expect(Set(try device.all(Transaction.self).map(\.title)) == ["Konto", "Gerät"])
        #expect(server.tables[.transactions]?[SyncFormat.key(id)]?.isDeleted == false)
        try await other.sync()
        #expect(Set(try other.all(Transaction.self).map(\.title)) == ["Konto", "Gerät"])
    }

    @Test(arguments: [false, true])
    func importingItKeepsOnePersonalArea(connectionLost: Bool) async throws {
        let server = FakeSyncServer()
        let other = try FakeDevice(server: server)
        let account = BudgetGroup.personal()
        other.context.insert(account)
        other.context.insert(Transaction(title: "Konto", amount: 2, group: account))
        try await other.sync()

        let device = try FakeDevice(server: server)
        let local = BudgetGroup.personal()
        device.context.insert(local)
        device.context.insert(Transaction(title: "Gerät", amount: 1, group: local))
        try device.context.save()
        let data = try ElyraBudgetBackupService.exportData(from: device.context)
        try await device.sync()

        let areas = try SyncEngine.areaKeys(in: device.context)
        try ElyraBudgetBackupService.importData(data, into: device.context)
        device.state.noteImport(try SyncEngine.rowKeys(in: device.context), replacing: areas, at: device.clock)
        if connectionLost {
            // The app ends right after the two areas became one: what was
            // stored by then is all the next run knows.
            var stored: SyncState?
            server.offlineWhen = {
                guard try device.all(BudgetGroup.self).map(\.id) == [account.id] else { return false }
                if stored == nil { stored = device.state }
                return true
            }
            _ = try? await device.sync()
            server.offlineWhen = nil
            device.state = try #require(stored)
        }
        let report = try await device.sync()
        try await device.sync()

        #expect(report.problems.isEmpty)
        let groups = try device.all(BudgetGroup.self)
        #expect(groups.map(\.id) == [account.id])
        #expect(server.tables[.households]?.count == 1)
        #expect(Set(try device.all(Transaction.self).map(\.title)) == ["Konto", "Gerät"])
        try await other.sync()
        #expect(Set(try other.all(Transaction.self).map(\.title)) == ["Konto", "Gerät"])
    }
}
