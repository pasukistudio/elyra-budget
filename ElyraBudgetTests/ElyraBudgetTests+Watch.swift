import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func watchContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private var watchCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func watchDate(_ y: Int, _ m: Int, _ d: Int) -> Date {
        watchCalendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private func watchSnapshot(
        area: BudgetGroup?, areas: [BudgetGroup], budgets: [Budget],
        transactions: [Transaction]
    ) -> WatchSnapshot {
        WatchSnapshotBuilder.build(
            area: area, areas: areas, budgets: budgets, transactions: transactions,
            currencyCode: "EUR",
            month: watchDate(2026, 12, 10), now: watchDate(2026, 12, 10),
            calendar: watchCalendar
        )
    }

    @Test func watchSnapshotSumsBudgetLimitsAndSpending() throws {
        let context = ModelContext(try watchContainer())
        let area = BudgetGroup(name: "Privat")
        let food = Budget(name: "Essen", limit: 300, group: area)
        let fun = Budget(name: "Freizeit", limit: 100, group: area)
        let other = BudgetGroup(name: "Andere")
        let foreign = Budget(name: "Fremd", limit: 999, group: other)
        [area, other].forEach(context.insert)
        [food, fun, foreign].forEach(context.insert)
        let a = Transaction(title: "A", amount: 120, date: watchDate(2026, 12, 3), budget: food)
        let b = Transaction(title: "B", amount: 30, date: watchDate(2026, 12, 4), budget: fun)
        let oldMonth = Transaction(title: "C", amount: 50, date: watchDate(2026, 11, 30), budget: food)
        let foreignTx = Transaction(title: "D", amount: 500, date: watchDate(2026, 12, 3), budget: foreign)
        [a, b, oldMonth, foreignTx].forEach(context.insert)

        let snapshot = watchSnapshot(
            area: area, areas: [area, other], budgets: [food, fun, foreign],
            transactions: [a, b, oldMonth, foreignTx]
        )

        #expect(snapshot.limit == 400)
        #expect(snapshot.spent == 150)
        #expect(snapshot.remaining == 250)
        #expect(snapshot.areaName == "Privat")
        #expect(snapshot.budgets.map(\.name) == ["Essen", "Freizeit"])
        #expect(snapshot.budgets[0].remaining == 180)
        #expect(snapshot.status == .green)
    }

    @Test func watchSnapshotPrefersAreaMonthlyBudgetAndCountsRefunds() throws {
        let context = ModelContext(try watchContainer())
        let area = BudgetGroup(name: "Privat")
        area.standardMonthlyBudget = 1000
        let food = Budget(name: "Essen", limit: 300, group: area)
        context.insert(area)
        context.insert(food)
        let expense = Transaction(amount: 200, date: watchDate(2026, 12, 3), budget: food)
        let refund = Transaction(amount: 50, date: watchDate(2026, 12, 5), type: .refund, budget: food)
        let income = Transaction(amount: 900, date: watchDate(2026, 12, 6), type: .income, budget: food)
        [expense, refund, income].forEach(context.insert)

        let snapshot = watchSnapshot(
            area: area, areas: [area], budgets: [food], transactions: [expense, refund, income]
        )

        #expect(snapshot.limit == 1000)
        #expect(snapshot.spent == 150)
        #expect(snapshot.remaining == 850)
    }

    @Test func watchSnapshotOverspentShowsNegativeRemaining() throws {
        let context = ModelContext(try watchContainer())
        let area = BudgetGroup(name: "Privat")
        let food = Budget(name: "Essen", limit: 100, group: area)
        context.insert(area)
        context.insert(food)
        let tx = Transaction(amount: 130.50, date: watchDate(2026, 12, 3), budget: food)
        context.insert(tx)

        let snapshot = watchSnapshot(area: area, areas: [area], budgets: [food], transactions: [tx])

        #expect(snapshot.remaining == Decimal(string: "-30.5")!)
        #expect(snapshot.status == .exceeded)
        #expect(snapshot.budgets[0].remaining == Decimal(string: "-30.5")!)
    }

    @Test func watchSnapshotSendsAStatusForEveryBudget() throws {
        let context = ModelContext(try watchContainer())
        let area = BudgetGroup(name: "Privat")
        area.greenBudgetThreshold = 50
        area.orangeBudgetThreshold = 80
        context.insert(area)
        let budgets = ["Grün", "Orange", "Rot", "Offen"].enumerated().map { index, name in
            Budget(name: name, limit: name == "Offen" ? 0 : 100, group: area, sortOrder: index)
        }
        budgets.forEach(context.insert)
        let spending = zip(budgets, [40, 60, 90, 10] as [Decimal]).map {
            Transaction(amount: $1, date: watchDate(2026, 12, 3), budget: $0)
        }
        spending.forEach(context.insert)

        let snapshot = watchSnapshot(area: area, areas: [area], budgets: budgets, transactions: spending)

        #expect(snapshot.budgets.map(\.status) == [.green, .orange, .warning, .noLimit])
        // The status reaches the watch.
        let sent = try WatchSnapshot.decode(from: snapshot.jsonData())
        #expect(sent.budgets == snapshot.budgets)
        // A snapshot of an older phone has none and still decodes.
        var old = snapshot
        old.budgets = old.budgets.map { line in
            var line = line
            line.status = nil
            return line
        }
        let decoded = try WatchSnapshot.decode(from: old.jsonData())
        #expect(decoded.budgets.allSatisfy { $0.status == nil })
    }

    @Test func watchSnapshotHidesArchivedBudgetsAndKeepsOrder() throws {
        let context = ModelContext(try watchContainer())
        let area = BudgetGroup(name: "Privat")
        let b2 = Budget(name: "Zweites", limit: 10, group: area, sortOrder: 2)
        let b1 = Budget(name: "Erstes", limit: 10, group: area, sortOrder: 1)
        let gone = Budget(name: "Weg", limit: 10, group: area, sortOrder: 0, isArchived: true)
        gone.updatedAt = watchDate(2026, 1, 1)
        [area].forEach(context.insert)
        [b2, b1, gone].forEach(context.insert)

        let snapshot = watchSnapshot(area: area, areas: [area], budgets: [b2, b1, gone], transactions: [])

        #expect(snapshot.budgets.map(\.name) == ["Erstes", "Zweites"])
        #expect(snapshot.limit == 20)
    }

    @Test func watchSnapshotFixedCostsFollowBudgetSetting() throws {
        let context = ModelContext(try watchContainer())
        let area = BudgetGroup(name: "Privat")
        let counts = Budget(name: "Miete", limit: 500, includesFixedCosts: true, group: area)
        let ignores = Budget(name: "Abos", limit: 100, includesFixedCosts: false, group: area)
        [area].forEach(context.insert)
        [counts, ignores].forEach(context.insert)
        let rent = Transaction(amount: 400, date: watchDate(2026, 12, 1), budget: counts)
        rent.fixedCostID = UUID()
        let sub = Transaction(amount: 20, date: watchDate(2026, 12, 1), budget: ignores)
        sub.fixedCostID = UUID()
        [rent, sub].forEach(context.insert)

        let snapshot = watchSnapshot(area: area, areas: [area], budgets: [counts, ignores], transactions: [rent, sub])

        #expect(snapshot.spent == 400)
        #expect(snapshot.budgets.first { $0.name == "Abos" }?.spent == 0)
    }

    @Test func watchSnapshotWithoutProCarriesNoAmountsOrNames() throws {
        let context = ModelContext(try watchContainer())
        let area = BudgetGroup(name: "Geheim")
        let food = Budget(name: "Essen", limit: 300, group: area)
        context.insert(area)
        context.insert(food)
        context.insert(Transaction(amount: 20, date: watchDate(2026, 12, 3), budget: food))
        try context.save()

        let snapshot = try WatchSyncService.makeSnapshot(
            context: context, hasPro: false, persistedAreaID: area.id.uuidString,
            now: watchDate(2026, 12, 10), calendar: watchCalendar
        )

        #expect(snapshot.hasPro == false)
        #expect(snapshot.areaName == nil)
        #expect(snapshot.budgets.isEmpty)
        #expect(snapshot.areas.isEmpty)
        #expect(snapshot.limit == 0 && snapshot.spent == 0)
        let json = String(decoding: try snapshot.jsonData(), as: UTF8.self)
        #expect(!json.contains("Geheim") && !json.contains("Essen"))
    }

    @Test func watchSnapshotJSONRoundTripKeepsExactAmounts() throws {
        let line = WatchSnapshot.BudgetLine(
            id: UUID(), name: "Essen", iconName: "cart.fill", colorHex: "#FF9500",
            limit: Decimal(string: "300.10")!, spent: Decimal(string: "0.30")!,
            remaining: Decimal(string: "299.80")!
        )
        let snapshot = WatchSnapshot(
            generatedAt: watchDate(2026, 12, 10), currencyCode: "EUR", hasPro: true,
            areaID: UUID(), areaName: "Privat", monthStart: watchDate(2026, 12, 1),
            limit: Decimal(string: "300.10")!, spent: Decimal(string: "0.30")!,
            remaining: Decimal(string: "299.80")!, status: .green, budgets: [line]
        )

        let data = try snapshot.jsonData()
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("\"remaining\":\"299.8\""))
        #expect(json.contains("\"version\":1"))
        #expect(try WatchSnapshot.decode(from: data) == snapshot)
    }

    @Test func watchSnapshotRejectsBrokenAmount() {
        let json = """
        {"version":1,"generatedAt":"2026-12-10T11:00:00Z","currencyCode":"EUR","hasPro":true,\
        "limit":"abc","spent":"0","remaining":"0","status":"green","budgets":[]}
        """
        #expect(throws: DecodingError.self) {
            _ = try WatchSnapshot.decode(from: Data(json.utf8))
        }
    }

    // MARK: - Warteschlange

    @Test func watchQueueIgnoresDuplicatesAndInvalidAmounts() {
        var queue = WatchExpenseQueue()
        let request = WatchExpenseRequest(amount: 4.20, createdAt: watchDate(2026, 12, 10))
        queue.enqueue(request)
        queue.enqueue(request)
        queue.enqueue(WatchExpenseRequest(amount: 0))
        queue.enqueue(WatchExpenseRequest(amount: -3))
        #expect(queue.pending == [request])
    }

    @Test func watchQueueUndoOnlyBeforeSendAndWithinTenSeconds() {
        var queue = WatchExpenseQueue()
        let created = watchDate(2026, 12, 10)
        let first = WatchExpenseRequest(amount: 5, createdAt: created)
        let second = WatchExpenseRequest(amount: 6, createdAt: created)
        let third = WatchExpenseRequest(amount: 7, createdAt: created)
        [first, second, third].forEach { queue.enqueue($0) }
        queue.markSent(second.id, at: created)

        let undoFirst = queue.undo(first.id, now: created.addingTimeInterval(9))
        let undoSent = queue.undo(second.id, now: created.addingTimeInterval(1))
        let undoLate = queue.undo(third.id, now: created.addingTimeInterval(11))
        #expect(undoFirst)
        #expect(!undoSent)
        #expect(!undoLate)
        #expect(queue.pending == [second, third])
        #expect(queue.unsent == [third])
    }

    @Test func watchQueueRepliesRemoveEntriesInEveryOutcome() {
        var queue = WatchExpenseQueue()
        let requests = (1...3).map { WatchExpenseRequest(amount: Decimal($0)) }
        requests.forEach { queue.enqueue($0) }

        let results = [
            queue.apply(WatchExpenseReply(id: requests[0].id, outcome: .booked)),
            queue.apply(WatchExpenseReply(id: requests[1].id, outcome: .duplicate)),
            queue.apply(WatchExpenseReply(id: requests[2].id, outcome: .rejected)),
            queue.apply(WatchExpenseReply(id: UUID(), outcome: .booked))
        ]
        #expect(results == [true, true, true, false])
        #expect(queue.isEmpty)
    }

    @Test func watchQueueSurvivesStorageRoundTrip() throws {
        var queue = WatchExpenseQueue()
        let request = WatchExpenseRequest(
            amount: Decimal(string: "12.34")!, budgetID: UUID(), areaID: UUID(),
            title: "Kaffee", createdAt: watchDate(2026, 12, 10)
        )
        queue.enqueue(request)
        queue.markSent(request.id, at: watchDate(2026, 12, 10))

        let restored = try WatchExpenseQueue.decode(from: try queue.jsonData())
        #expect(restored == queue)
        #expect(restored.pending.first?.amount == Decimal(string: "12.34"))
    }

    // MARK: - Austausch mit der Uhr

    @MainActor
    private final class FakeWatchTransport: WatchSessionTransport {
        var canSend = true
        var sent: [[String: Any]] = []
        var replies: [[String: Any]] = []
        var started = false
        var onNeedsSnapshot: (() -> Void)?
        var onExpense: ((WatchExpenseRequest, @escaping (WatchExpenseReply) -> Void) -> Void)?
        func start() { started = true }
        func send(context: [String: Any]) throws { sent.append(context) }
        func send(reply: [String: Any]) { replies.append(reply) }

        var lastSnapshot: WatchSnapshot? {
            sent.last.flatMap { try? WatchMessage.snapshot(from: $0) }
        }
    }

    // MARK: - Uhr fragt, ohne dass eine Oberfläche läuft

    @MainActor
    private final class Background {
        let container: ModelContainer
        let transport = FakeWatchTransport()
        let defaults: UserDefaults
        let model: WatchSyncModel
        let food: Budget
        /// Die Buchungen bei jedem neuen Planen der Mitteilungen.
        let replans = Replans()

        final class Replans {
            var bookings: [Int] = []
            var brings: Decimal = 0
        }
        /// The bookings on the phone at each sync with the account.
        let syncs = Replans()

        init(container: ModelContainer, pro: Bool) throws {
            self.container = container
            let context = container.mainContext
            let first = BudgetGroup(name: "Privat")
            let second = BudgetGroup(name: "Haushalt")
            first.createdAt = Date(timeIntervalSince1970: 1_000)
            second.createdAt = Date(timeIntervalSince1970: 2_000)
            food = Budget(name: "Essen", limit: 300, group: second)
            context.insert(first)
            context.insert(second)
            context.insert(food)
            try context.save()
            let name = "watch-background-\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: name)!
            defaults.set(second.id.uuidString, forKey: WatchSyncModel.areaKey)
            model = WatchSyncModel(
                context: context, transport: transport, defaults: defaults,
                checkPro: { pro },
                replanNotifications: { [replans] context in
                    replans.bookings.append((try? context.fetchCount(FetchDescriptor<Transaction>())) ?? -1)
                },
                syncAccount: { [syncs] context in
                    syncs.bookings.append((try? context.fetchCount(FetchDescriptor<Transaction>())) ?? -1)
                    guard syncs.brings > 0, let area = try? context.fetch(FetchDescriptor<Budget>()).first else {
                        return false
                    }
                    // What another device booked arrives with the sync.
                    context.insert(Transaction(title: "Konto", amount: syncs.brings, budget: area, group: area.group))
                    try? context.save()
                    return true
                }
            )
            model.start()
        }

        func ask() async {
            transport.onNeedsSnapshot?()
            await model.answering?.value
        }
    }

    @Test @MainActor func watchGetsSnapshotWithoutInterface() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        #expect(phone.transport.started)
        await phone.ask()
        let snapshot = try #require(phone.transport.lastSnapshot)
        #expect(snapshot.hasPro)
        #expect(snapshot.areaName == "Haushalt")
        #expect(snapshot.areas.map(\.name) == ["Privat", "Haushalt"])
    }

    @Test @MainActor func watchGetsTheStateOnlyOnceItCanBeSent() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        phone.transport.canSend = false
        phone.model.scheduleRefresh(hasPro: true)
        try await Task.sleep(for: .milliseconds(700))
        await phone.ask()
        #expect(phone.transport.sent.isEmpty)
        #expect(phone.model.snapshotsBuilt == 0)

        // The session becomes usable: the state is calculated then.
        phone.transport.canSend = true
        await phone.ask()
        let snapshot = try #require(phone.transport.lastSnapshot)
        #expect(snapshot.areaName == "Haushalt")
        #expect(snapshot.areas.first { $0.name == "Haushalt" }?.limit == snapshot.limit)
    }

    @Test @MainActor func watchGetsNoProHintWithoutInterface() async throws {
        let phone = try Background(container: try watchContainer(), pro: false)
        await phone.ask()
        #expect(phone.transport.sent.isEmpty)

        // Erst wenn die Oberfläche das Nein bestätigt, sieht die Uhr den Hinweis.
        phone.model.scheduleRefresh(hasPro: false)
        await phone.ask()
        #expect(phone.transport.lastSnapshot?.hasPro == false)
    }

    @Test @MainActor func watchExpenseWithoutInterfaceIsBookedOnceAndAnswered() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        let request = WatchExpenseRequest(amount: 12, budgetID: phone.food.id)
        var outcomes: [WatchExpenseReply.Outcome] = []
        phone.transport.onExpense?(request) { outcomes.append($0.outcome) }
        phone.transport.onExpense?(request) { outcomes.append($0.outcome) }
        await phone.model.answering?.value

        #expect(outcomes == [.booked, .duplicate])
        #expect(phone.transport.replies.count == 2)
        #expect(try phone.container.mainContext.fetchCount(FetchDescriptor<Transaction>()) == 1)
        #expect(phone.transport.lastSnapshot?.remaining == 288)
    }

    @Test @MainActor func watchExpenseWaitsWhileOwnDataIsStillMissing() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        phone.defaults.set(true, forKey: SwitchMemory.restorePendingKey)
        var outcomes: [WatchExpenseReply.Outcome] = []
        phone.transport.onExpense?(WatchExpenseRequest(amount: 12, budgetID: phone.food.id)) {
            outcomes.append($0.outcome)
        }
        await phone.ask()
        #expect(outcomes.isEmpty && phone.transport.sent.isEmpty)

        phone.defaults.set(false, forKey: SwitchMemory.restorePendingKey)
        await phone.ask()
        #expect(outcomes == [.booked])
        #expect(phone.transport.lastSnapshot?.remaining == 288)
    }

    @Test @MainActor func watchStateCountsDueBookingsWithoutInterface() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        let context = phone.container.mainContext
        let rent = FixedCost(
            title: "Miete", amount: 100, anchorDate: Calendar.autoupdatingCurrent.startOfDay(for: .now),
            dayOfMonth: Calendar.autoupdatingCurrent.component(.day, from: .now),
            budget: phone.food, group: phone.food.group
        )
        context.insert(rent)
        try context.save()

        await phone.ask()
        await phone.ask()
        #expect(try context.fetchCount(FetchDescriptor<Transaction>()) == 1)
        #expect(phone.transport.lastSnapshot?.remaining == 200)
    }

    @Test @MainActor func watchExpenseFollowsAreaAndBudgetToTheirNewIDs() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        let area = try #require(phone.food.group)
        let (oldArea, oldBudget) = (area.id, phone.food.id)
        let request = WatchExpenseRequest(amount: 12, budgetID: oldBudget, areaID: oldArea)
        // The first sign-in and a copy into another account both rename.
        area.id = UUID()
        phone.food.id = UUID()
        let renamed = RenamedIDs(defaults: phone.defaults)
        renamed.record([oldArea: area.id, oldBudget: phone.food.id])
        phone.defaults.set(area.id.uuidString, forKey: WatchSyncModel.areaKey)
        try phone.container.mainContext.save()

        var outcomes: [WatchExpenseReply.Outcome] = []
        phone.transport.onExpense?(request) { outcomes.append($0.outcome) }
        await phone.model.answering?.value

        #expect(outcomes == [.booked])
        let snapshot = try #require(phone.transport.lastSnapshot)
        #expect(snapshot.remaining == 288)
        // The choice made on the watch stays with the renamed area.
        #expect(!snapshot.dropsSelection(oldArea))
        #expect(snapshot.showing(areaID: oldArea).areaID == area.id)
        let decoded = try WatchSnapshot.decode(from: try snapshot.jsonData())
        #expect(decoded.areas.first { $0.id == area.id }?.formerIDs == [oldArea])
    }

    @Test func renamedIDsFollowAWayBack() throws {
        let renamed = RenamedIDs(defaults: try #require(UserDefaults(suiteName: "renamed-\(UUID())")))
        let (first, second) = (UUID(), UUID())
        renamed.record([first: second])
        renamed.record([second: first])
        #expect(renamed.current(second) == first)
        #expect(renamed.current(first) == first)
        #expect(renamed.former(of: first) == [second])
    }

    @Test @MainActor func watchBookingSyncsWithTheAccountWithoutInterface() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        phone.syncs.brings = 8
        phone.transport.onExpense?(WatchExpenseRequest(amount: 12, budgetID: phone.food.id)) { _ in }
        await phone.model.syncing?.value
        await phone.model.answering?.value

        #expect(phone.syncs.bookings == [1])
        #expect(phone.replans.bookings.last == 2)
        #expect(phone.transport.lastSnapshot?.remaining == 280)
    }

    @Test @MainActor func watchDoesNotSyncWhenNothingWasBooked() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        await phone.ask()
        phone.transport.onExpense?(WatchExpenseRequest(amount: 12, budgetID: UUID())) { _ in }
        phone.defaults.set(true, forKey: SwitchMemory.restorePendingKey)
        phone.transport.onExpense?(WatchExpenseRequest(amount: 12, budgetID: phone.food.id)) { _ in }
        await phone.model.answering?.value

        #expect(phone.model.syncing == nil)
    }

    private func sampleSnapshot(
        remaining: Decimal = 100, at date: Date? = nil
    ) -> WatchSnapshot {
        WatchSnapshot(
            generatedAt: date ?? watchDate(2026, 12, 10), currencyCode: "EUR", hasPro: true,
            areaName: "Privat", limit: 300, spent: 300 - remaining, remaining: remaining,
            status: .green
        )
    }

    @Test func watchMessageRoundTripAndMissingKey() throws {
        let snapshot = sampleSnapshot()
        let context = try WatchMessage.context(for: snapshot)
        #expect(try WatchMessage.snapshot(from: context) == snapshot)
        #expect(try WatchMessage.snapshot(from: [:]) == nil)
    }

    @Test func watchMessageRejectsNewerVersion() throws {
        var snapshot = sampleSnapshot()
        snapshot.version = WatchSnapshot.currentVersion + 1
        let data = try snapshot.jsonData()
        #expect(throws: WatchMessage.DecodingFailure.unsupportedVersion(WatchSnapshot.currentVersion + 1)) {
            _ = try WatchMessage.snapshot(fromData: data)
        }
    }

    @Test func watchSyncSendsOnlyChangedContent() {
        let transport = FakeWatchTransport()
        let service = WatchSyncService(transport: transport)
        service.push(sampleSnapshot(remaining: 100, at: watchDate(2026, 12, 10)))
        service.push(sampleSnapshot(remaining: 100, at: watchDate(2026, 12, 11)))
        #expect(transport.sent.count == 1)
        service.push(sampleSnapshot(remaining: 80))
        #expect(transport.sent.count == 2)
    }

    @Test func watchSyncHoldsBackUntilSessionIsReadyThenResends() {
        let transport = FakeWatchTransport()
        transport.canSend = false
        let service = WatchSyncService(transport: transport)
        service.push(sampleSnapshot())
        #expect(transport.sent.isEmpty)

        transport.canSend = true
        service.resend()
        #expect(transport.sent.count == 1)
        // Ein zweites `push` mit gleichem Inhalt bleibt unterdrückt.
        service.push(sampleSnapshot())
        #expect(transport.sent.count == 1)
    }

    @Test func watchSnapshotFromStoreUsesSavedAreaAndProFlag() throws {
        let context = ModelContext(try watchContainer())
        let first = BudgetGroup(name: "Privat")
        let second = BudgetGroup(name: "Reise")
        first.createdAt = watchDate(2026, 1, 1)
        second.createdAt = watchDate(2026, 2, 1)
        let trip = Budget(name: "Hotel", limit: 500, group: second)
        context.insert(first)
        context.insert(second)
        context.insert(trip)
        let tx = Transaction(amount: 200, date: watchDate(2026, 12, 3), budget: trip)
        context.insert(tx)
        let now = watchDate(2026, 12, 10)

        let chosen = try WatchSyncService.makeSnapshot(
            context: context, hasPro: true, persistedAreaID: second.id.uuidString,
            now: now, calendar: watchCalendar
        )
        #expect(chosen.areaName == "Reise")
        #expect(chosen.remaining == 300)

        let fallback = try WatchSyncService.makeSnapshot(
            context: context, hasPro: true, persistedAreaID: "",
            now: now, calendar: watchCalendar
        )
        #expect(fallback.areaName == "Privat")

        let locked = try WatchSyncService.makeSnapshot(
            context: context, hasPro: false, persistedAreaID: second.id.uuidString,
            now: now, calendar: watchCalendar
        )
        #expect(locked.hasPro == false && locked.areaName == nil && locked.budgets.isEmpty)
    }

    // MARK: - Ausgaben von der Uhr

    private func intakeSetup() throws -> (ModelContext, BudgetGroup, Budget) {
        let context = ModelContext(try watchContainer())
        let area = BudgetGroup(name: "Privat")
        let food = Budget(name: "Essen", limit: 300, group: area)
        context.insert(area)
        context.insert(food)
        try context.save()
        return (context, area, food)
    }

    @Test func watchIntakeBooksExpenseWithWatchIDAndRejectsRepeat() throws {
        let (context, area, food) = try intakeSetup()
        let request = WatchExpenseRequest(
            amount: Decimal(string: "4.20")!, budgetID: food.id, areaID: area.id,
            createdAt: watchDate(2026, 12, 10)
        )

        let first = WatchExpenseIntake.book(request, in: context)
        let second = WatchExpenseIntake.book(request, in: context)

        #expect(first == WatchExpenseReply(id: request.id, outcome: .booked))
        #expect(second == WatchExpenseReply(id: request.id, outcome: .duplicate))
        let booked = try context.fetch(FetchDescriptor<Transaction>())
        #expect(booked.count == 1)
        #expect(booked[0].id == request.id)
        #expect(booked[0].amount == Decimal(string: "4.20")!)
        #expect(booked[0].type == .expense)
        #expect(booked[0].budget === food)
        #expect(booked[0].title == "Essen")
    }

    @Test func watchIntakeRejectsUnknownBudgetAreaAndBadAmount() throws {
        let (context, area, food) = try intakeSetup()
        let other = BudgetGroup(name: "Reise")
        let foreignBudget = Budget(name: "Hotel", limit: 100, group: other)
        context.insert(other)
        context.insert(foreignBudget)

        let outcomes = [
            WatchExpenseRequest(amount: 5, budgetID: UUID(), areaID: area.id),
            WatchExpenseRequest(amount: 5, budgetID: food.id, areaID: UUID()),
            WatchExpenseRequest(amount: 5, budgetID: foreignBudget.id, areaID: area.id),
            WatchExpenseRequest(amount: 0, budgetID: food.id, areaID: area.id)
        ].map { WatchExpenseIntake.book($0, in: context).outcome }

        #expect(outcomes == [.rejected, .rejected, .rejected, .rejected])
        #expect(try context.fetch(FetchDescriptor<Transaction>()).isEmpty)
    }

    @Test func watchIntakeWithoutBudgetUsesAreaAndTitle() throws {
        let (context, area, _) = try intakeSetup()
        let request = WatchExpenseRequest(amount: 9, areaID: area.id, title: " Kaffee ")

        #expect(WatchExpenseIntake.book(request, in: context).outcome == .booked)
        let booked = try #require(try context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(booked.budget == nil)
        #expect(booked.group === area)
        #expect(booked.title == "Kaffee")
    }

    @Test func watchExpenseBookedOnPhoneChangesNextSnapshot() throws {
        let (context, area, food) = try intakeSetup()
        let now = Date()
        let request = WatchExpenseRequest(amount: 25, budgetID: food.id, areaID: area.id, createdAt: now)
        _ = WatchExpenseIntake.book(request, in: context)

        let snapshot = try WatchSyncService.makeSnapshot(
            context: context, hasPro: true, persistedAreaID: area.id.uuidString, now: now
        )
        #expect(snapshot.spent == 25)
        #expect(snapshot.remaining == 275)
    }

    @Test func watchQueueSendsOnlyAfterUndoWindowAndResendsAfterSilence() {
        var queue = WatchExpenseQueue()
        let created = watchDate(2026, 12, 10)
        let request = WatchExpenseRequest(amount: 5, createdAt: created)
        queue.enqueue(request)

        #expect(queue.dueForSending(now: created.addingTimeInterval(10)).isEmpty)
        #expect(queue.dueForSending(now: created.addingTimeInterval(11)) == [request])

        queue.markSent(request.id, at: created.addingTimeInterval(11))
        #expect(queue.dueForSending(now: created.addingTimeInterval(60)).isEmpty)
        #expect(queue.dueForRetry(now: created.addingTimeInterval(200)).isEmpty)
        #expect(queue.dueForRetry(now: created.addingTimeInterval(400)) == [request])
    }

    /// Ein Tipp am Ende des Rings zählt noch, gesendet wird erst danach.
    @Test func watchQueueUndoAtTheEndOfTheWindowStillWorks() {
        var queue = WatchExpenseQueue()
        let created = watchDate(2026, 12, 10)
        let request = WatchExpenseRequest(amount: 5, createdAt: created)
        queue.enqueue(request)

        let end = created.addingTimeInterval(10.4)
        #expect(queue.dueForSending(now: end).isEmpty)
        #expect(queue.canUndo(request.id, now: end))
        #expect(!queue.isHandedOver(request.id))
        #expect(!queue.canUndo(request.id, now: created.addingTimeInterval(11)))
        // Zu spät, aber noch nicht gesendet: nicht „übergeben“.
        #expect(!queue.isHandedOver(request.id))

        // Vorzeitig übergeben (keine Laufzeit mehr): nicht mehr zurücknehmbar.
        queue.markSent(request.id, at: created.addingTimeInterval(2))
        #expect(queue.isHandedOver(request.id))
        let undone = queue.undo(request.id, now: created.addingTimeInterval(3))
        #expect(!undone)
        #expect(queue.pending == [request])
    }

    @Test func watchQueueRetriesWithGrowingDistance() {
        var queue = WatchExpenseQueue()
        let created = watchDate(2026, 12, 10)
        let request = WatchExpenseRequest(amount: 5, createdAt: created)
        queue.enqueue(request)
        var sent = created.addingTimeInterval(11)
        queue.markSent(request.id, at: sent)

        for delay: TimeInterval in [300, 1800, 7200, 43_200, 43_200] {
            #expect(queue.dueForRetry(now: sent.addingTimeInterval(delay - 1)).isEmpty)
            sent = sent.addingTimeInterval(delay)
            #expect(queue.dueForRetry(now: sent) == [request])
            queue.markSent(request.id, at: sent)
        }
    }

    @Test func watchQueueGivesUpAfterDaysAndCanSendAgainOrDiscard() {
        var queue = WatchExpenseQueue()
        let created = watchDate(2026, 12, 10)
        let request = WatchExpenseRequest(amount: 5, createdAt: created)
        queue.enqueue(request)
        queue.markSent(request.id, at: created.addingTimeInterval(11))

        let later = created.addingTimeInterval(4 * 86_400)
        #expect(queue.undelivered(now: created.addingTimeInterval(2 * 86_400)).isEmpty)
        #expect(queue.undelivered(now: later).map(\.id) == [request.id])
        #expect(queue.dueForRetry(now: later).isEmpty)
        // Bleibt abgezogen, bis man sich entscheidet.
        #expect(queue.pending == [request])

        var again = queue
        again.retry(request.id, now: later)
        #expect(again.undelivered(now: later).isEmpty)
        #expect(again.dueForSending(now: later) == [request])
        #expect(!again.canUndo(request.id, now: later))
        again.markSent(request.id, at: later)
        #expect(again.undelivered(now: later.addingTimeInterval(86_400)).isEmpty)
        #expect(again.dueForRetry(now: later.addingTimeInterval(300)) == [request])

        queue.discard(request.id)
        #expect(queue.isEmpty)
        #expect(queue.pending.isEmpty)
        // Eine späte Antwort ändert nichts mehr.
        let late = queue.apply(WatchExpenseReply(id: request.id, outcome: .booked))
        #expect(!late)
    }

    @Test func watchQueueKeepsBookedExpenseUntilASnapshotHasIt() throws {
        var queue = WatchExpenseQueue()
        let created = watchDate(2026, 12, 10)
        let first = WatchExpenseRequest(amount: 5, createdAt: created)
        let second = WatchExpenseRequest(amount: 6, createdAt: created)
        [first, second].forEach { queue.enqueue($0) }
        queue.markSent(first.id, at: created)
        queue.markSent(second.id, at: created)
        let answered = created.addingTimeInterval(20)
        queue.apply(WatchExpenseReply(id: first.id, outcome: .booked), at: answered)
        queue.apply(WatchExpenseReply(id: second.id, outcome: .duplicate), at: answered)

        // Beantwortet: weiter abgezogen, aber nie mehr gesendet.
        #expect(queue.isEmpty)
        #expect(queue.pending == [first, second])
        #expect(queue.dueForRetry(now: created.addingTimeInterval(9_000)).isEmpty)
        #expect(queue.dueForSending(now: created.addingTimeInterval(9_000)).isEmpty)

        var restored = try WatchExpenseQueue.decode(from: queue.jsonData())
        // Ein Stand von vorher ändert nichts.
        let unchanged = restored.confirm([], generatedAt: created)
        #expect(!unchanged)
        restored.confirm([first.id], generatedAt: created)
        #expect(restored.pending.map(\.id) == [second.id])
        // Ein späterer Stand (älteres Telefon ohne IDs) enthält die Buchung.
        restored.confirm(nil, generatedAt: answered.addingTimeInterval(1))
        #expect(restored.pending.isEmpty)
    }

    /// Ein älteres iPhone nennt keine gebuchten IDs: der Abzug darf weder
    /// bleiben, wenn der Stand vor der Antwort kommt, noch wenn er in
    /// derselben Sekunde wie die Antwort entsteht.
    @Test func watchQueueDoesNotSubtractTwiceWithAnOlderPhone() {
        let created = watchDate(2026, 12, 10)
        let sent = created.addingTimeInterval(11.6)
        let request = WatchExpenseRequest(amount: 5, createdAt: created)
        var queue = WatchExpenseQueue()
        queue.enqueue(request)
        queue.markSent(request.id, at: sent)
        let reply = WatchExpenseReply(id: request.id, outcome: .booked)

        // Stand vor der Antwort.
        var early = queue
        let generated = created.addingTimeInterval(12)
        early.confirm(nil, generatedAt: generated)
        #expect(early.pending == [request])
        early.apply(reply, at: created.addingTimeInterval(60))
        early.confirm(nil, generatedAt: generated)
        #expect(early.pending.isEmpty)

        // Stand nach der Antwort, auf die Sekunde abgeschnitten.
        var late = queue
        late.apply(reply, at: created.addingTimeInterval(11.8))
        late.confirm(nil, generatedAt: created.addingTimeInterval(11))
        #expect(late.pending.isEmpty)

        // Ein Stand von vor der Übergabe enthält die Buchung nicht.
        var stale = queue
        stale.apply(reply, at: created.addingTimeInterval(20))
        stale.confirm(nil, generatedAt: created.addingTimeInterval(5))
        #expect(stale.pending == [request])
    }

    @Test func watchQueueReadsWhatThePreviousVersionStored() throws {
        let old = Data(#"""
        {"entries":[{"request":{"id":"00000000-0000-0000-0000-000000000001","amount":"12.5",\#
        "title":"","createdAt":"2026-12-10T10:00:00Z"},"sentAt":"2026-12-10T10:00:11Z",\#
        "budgetName":"Essen","currencyCode":"EUR"}],"rejected":[]}
        """#.utf8)
        var queue = try WatchExpenseQueue.decode(from: old)
        let request = try #require(queue.pending.first)
        #expect(request.amount == Decimal(string: "12.5"))
        let soon = request.createdAt.addingTimeInterval(600)
        #expect(queue.dueForRetry(now: soon) == [request])
        // Der eine Versuch von damals zählt mit: danach eine halbe Stunde.
        queue.markSent(request.id, at: soon)
        #expect(queue.dueForRetry(now: soon.addingTimeInterval(600)).isEmpty)
        #expect(queue.undelivered(now: request.createdAt.addingTimeInterval(4 * 86_400)).count == 1)
    }

    @Test func watchExpenseUserInfoRoundTrip() throws {
        let request = WatchExpenseRequest(
            amount: Decimal(string: "7.05")!, budgetID: UUID(), areaID: UUID(),
            title: "Bäcker", createdAt: watchDate(2026, 12, 10)
        )
        let reply = WatchExpenseReply(id: request.id, outcome: .duplicate)

        #expect(WatchMessage.expense(from: try WatchMessage.userInfo(for: request)) == request)
        #expect(WatchMessage.reply(from: try WatchMessage.userInfo(for: reply)) == reply)
        #expect(WatchMessage.expense(from: [:]) == nil)
    }

    // MARK: - Complication

    @Test func watchSharedStoreRoundTripAndIgnoresBrokenOrNewerData() throws {
        let suite = "watch.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WatchSharedStore(defaults: defaults)
        #expect(store.load() == nil)

        let snapshot = sampleSnapshot()
        store.save(snapshot)
        #expect(store.load() == snapshot)

        defaults.set(Data("kaputt".utf8), forKey: WatchSharedStore.snapshotKey)
        #expect(store.load() == nil)

        var newer = sampleSnapshot()
        newer.version = WatchSnapshot.currentVersion + 1
        defaults.set(try newer.jsonData(), forKey: WatchSharedStore.snapshotKey)
        #expect(store.load() == nil)
    }

    @Test func watchComplicationStatesFollowSnapshot() {
        #expect(WatchComplicationContent(snapshot: nil).state == .empty)

        let locked = WatchComplicationContent(snapshot: .locked(currencyCode: "EUR", generatedAt: Date()))
        #expect(locked.state == .locked)
        #expect(locked.areaName == nil)

        let content = WatchComplicationContent(snapshot: sampleSnapshot(remaining: 75), now: watchDate(2026, 12, 10), calendar: watchCalendar)
        #expect(content.state == .budget)
        #expect(content.areaName == "Privat")
        #expect(content.remaining == 75)
        #expect(content.hasLimit)
        #expect(content.usedFraction == 0.75)
    }

    @Test func watchComplicationClampsOverspendingAndHandlesNoLimit() {
        let over = WatchComplicationContent(snapshot: sampleSnapshot(remaining: -50), now: watchDate(2026, 12, 10), calendar: watchCalendar)
        #expect(over.usedFraction == 1)
        #expect(over.remaining == -50)

        let noLimit = WatchComplicationContent(snapshot: WatchSnapshot(
            generatedAt: Date(), currencyCode: "EUR", hasPro: true,
            limit: 0, spent: 40, remaining: -40, status: .noLimit
        ))
        #expect(!noLimit.hasLimit)
        #expect(noLimit.usedFraction == 0)
    }

    // MARK: - Bereich auf der Uhr wählen

    private func twoAreaSetup() throws -> (ModelContext, BudgetGroup, BudgetGroup, Budget) {
        let context = ModelContext(try watchContainer())
        let first = BudgetGroup(name: "Privat")
        let second = BudgetGroup(name: "Reise")
        first.createdAt = watchDate(2026, 1, 1)
        second.createdAt = watchDate(2026, 2, 1)
        let food = Budget(name: "Essen", limit: 300, group: first)
        let hotel = Budget(name: "Hotel", limit: 500, group: second)
        context.insert(first)
        context.insert(second)
        context.insert(food)
        context.insert(hotel)
        context.insert(Transaction(amount: 200, date: watchDate(2026, 12, 3), budget: hotel))
        try context.save()
        return (context, first, second, hotel)
    }

    private func storeSnapshot(_ context: ModelContext) throws -> WatchSnapshot {
        try WatchSyncService.makeSnapshot(
            context: context, hasPro: true, persistedAreaID: "",
            now: watchDate(2026, 12, 10), calendar: watchCalendar
        )
    }

    @Test func watchSnapshotCarriesEveryActiveArea() throws {
        let (context, first, second, _) = try twoAreaSetup()
        let gone = BudgetGroup(name: "Alt")
        gone.isArchived = true
        context.insert(gone)
        let snapshot = try storeSnapshot(context)

        #expect(snapshot.areaID == first.id)
        #expect(snapshot.areas.map(\.id) == [first.id, second.id])
        #expect(snapshot.areas[1].remaining == 300)
        #expect(snapshot.areas[1].budgets.map(\.name) == ["Hotel"])
        #expect(try WatchSnapshot.decode(from: snapshot.jsonData()).areas == snapshot.areas)
    }

    @Test func watchSelectionShowsChosenAreaAndFallsBack() throws {
        let (context, first, second, _) = try twoAreaSetup()
        let snapshot = try storeSnapshot(context)

        let chosen = snapshot.showing(areaID: second.id)
        #expect(chosen.areaName == "Reise")
        #expect(chosen.remaining == 300)
        #expect(chosen.budgets.map(\.name) == ["Hotel"])
        #expect(WatchComplicationContent(snapshot: chosen, now: watchDate(2026, 12, 10), calendar: watchCalendar).areaName == "Reise")
        #expect(snapshot.showing(areaID: nil).areaID == first.id)
        #expect(snapshot.showing(areaID: UUID()).areaID == first.id)
        #expect(!snapshot.dropsSelection(second.id))

        // Bereich am Telefon archiviert: zurück zum Telefon, Wahl verfällt.
        second.isArchived = true
        try context.save()
        let later = try storeSnapshot(context)
        #expect(later.dropsSelection(second.id))
        #expect(later.showing(areaID: second.id).areaID == first.id)
    }

    @Test func watchSnapshotFromOlderPhoneKeepsSelectionAndDecodes() throws {
        let json = """
        {"budgets":[],"currencyCode":"EUR","generatedAt":"2026-12-07T10:00:00Z","hasPro":true,
         "areaName":"Privat","limit":"300","remaining":"100","spent":"200","status":"green","version":1}
        """
        let old = try WatchMessage.snapshot(fromData: Data(json.utf8))
        let selected = UUID()
        #expect(old.areas.isEmpty)
        #expect(!old.dropsSelection(selected))
        #expect(old.showing(areaID: selected) == old)

        let locked = WatchSnapshot.locked(currencyCode: "EUR", generatedAt: Date())
        #expect(!locked.dropsSelection(selected))
    }

    @Test func watchSnapshotStaysWithinContextSize() throws {
        let (context, first, _, _) = try twoAreaSetup()
        let snapshot = try storeSnapshot(context)
        let small = snapshot.fitting(maximumBytes: 10)
        #expect(small.areas.map(\.id) == [first.id])
        #expect(snapshot.fitting() == snapshot)
    }

    @Test func watchIntakeBooksIntoAreaChosenOnWatch() throws {
        let (context, _, second, hotel) = try twoAreaSetup()
        let chosen = try storeSnapshot(context).showing(areaID: second.id)
        let reply = WatchExpenseIntake.book(
            WatchExpenseRequest(amount: 40, budgetID: hotel.id, areaID: chosen.areaID),
            in: context
        )
        #expect(reply.outcome == .booked)
        #expect(try storeSnapshot(context).showing(areaID: second.id).remaining == 260)
    }

    @Test func watchComplicationShowsOwnAreaOrTheFirstOne() throws {
        let (context, first, second, _) = try twoAreaSetup()
        // Am Telefon ist der zweite Bereich gewählt, das ändert nichts.
        let snapshot = try WatchSyncService.makeSnapshot(
            context: context, hasPro: true, persistedAreaID: second.id.uuidString,
            now: watchDate(2026, 12, 10), calendar: watchCalendar
        )

        #expect(WatchComplicationContent(snapshot: snapshot, areaID: second.id, now: watchDate(2026, 12, 10), calendar: watchCalendar).areaName == "Reise")
        #expect(WatchComplicationContent(snapshot: snapshot, areaID: first.id, now: watchDate(2026, 12, 10), calendar: watchCalendar).areaName == "Privat")
        // Ohne Wahl und bei unbekanntem Bereich: der erste.
        #expect(WatchComplicationContent(snapshot: snapshot, areaID: nil, now: watchDate(2026, 12, 10), calendar: watchCalendar).areaName == "Privat")
        #expect(WatchComplicationContent(snapshot: snapshot, areaID: UUID(), now: watchDate(2026, 12, 10), calendar: watchCalendar).areaName == "Privat")

        // Archiviert: zurück auf den ersten verbliebenen.
        first.isArchived = true
        try context.save()
        let later = try storeSnapshot(context)
        #expect(WatchComplicationContent(snapshot: later, areaID: first.id, now: watchDate(2026, 12, 10), calendar: watchCalendar).areaName == "Reise")
    }

    @Test func watchComplicationWithoutAreaListUsesPhoneValues() {
        let content = WatchComplicationContent(snapshot: sampleSnapshot(remaining: 75), areaID: UUID(), now: watchDate(2026, 12, 10), calendar: watchCalendar)
        #expect(content.areaName == "Privat")
        #expect(content.remaining == 75)
        let locked = WatchSnapshot.locked(currencyCode: "EUR", generatedAt: Date())
        #expect(WatchComplicationContent(snapshot: locked, areaID: nil).state == .locked)
        #expect(WatchComplicationContent(snapshot: nil, areaID: nil).state == .empty)
    }

    @Test func devAndStoreAppKeepSeparateComplicationData() {
        let store = WatchSharedStore.key(bundleID: "de.pasukistudio.elyrabudget.watchkitapp.widgets")
        // Der Schlüssel der Store-App darf sich nicht ändern.
        #expect(store == "complication.snapshot")
        #expect(WatchSharedStore.key(bundleID: "de.pasukistudio.elyrabudget.dev.watchkitapp") != store)
        #expect(WatchSharedStore.key(bundleID: "de.pasukistudio.elyrabudget.dev.watchkitapp.widgets")
            == WatchSharedStore.key(bundleID: "de.pasukistudio.elyrabudget.dev.watchkitapp"))
    }

    // MARK: - Monatswechsel

    @Test func watchSnapshotFromEarlierMonthIsOutdated() {
        var snapshot = sampleSnapshot(at: watchDate(2026, 11, 30))
        snapshot.monthStart = watchCalendar.date(from: DateComponents(year: 2026, month: 11, day: 1))
        #expect(!snapshot.isOutdated(now: watchDate(2026, 11, 30), calendar: watchCalendar))
        #expect(snapshot.isOutdated(now: watchDate(2026, 12, 1), calendar: watchCalendar))
        #expect(snapshot.isOutdated(now: watchDate(2027, 1, 1), calendar: watchCalendar))
        // Eine Uhr in einer anderen Zeitzone sieht denselben Monat.
        var west = watchCalendar
        west.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        #expect(!snapshot.isOutdated(now: watchDate(2026, 11, 2), calendar: west))
        // Ohne Monatsanfang zählt, wann der Stand entstand.
        #expect(sampleSnapshot(at: watchDate(2026, 11, 30))
            .isOutdated(now: watchDate(2026, 12, 1), calendar: watchCalendar))

        let content = WatchComplicationContent(
            snapshot: snapshot, now: watchDate(2026, 12, 1), calendar: watchCalendar
        )
        #expect(content.state == .newMonth)
        #expect(content.remaining == 0)
        #expect(snapshot.perRemainingDay(today: watchDate(2026, 12, 1), calendar: watchCalendar) == nil)
    }

    // MARK: - Wartende Ausgaben

    private func pendingSetup() throws -> (WatchSnapshot, BudgetGroup, BudgetGroup, Budget) {
        let (context, first, second, hotel) = try twoAreaSetup()
        return (try storeSnapshot(context), first, second, hotel)
    }

    @Test func watchPendingExpensesAreTakenOffRightAway() throws {
        let (snapshot, first, second, hotel) = try pendingSetup()
        let request = WatchExpenseRequest(
            amount: 100, budgetID: hotel.id, areaID: second.id, createdAt: watchDate(2026, 12, 10)
        )
        let adjusted = snapshot.applying([request], calendar: watchCalendar)

        let trip = adjusted.showing(areaID: second.id)
        #expect(trip.spent == 300)
        #expect(trip.remaining == 200)
        #expect(trip.budgets.first?.remaining == 200)
        #expect(trip.status == .green)
        #expect(trip.freeForDays == 200)
        // Der andere Bereich bleibt, wie er ist.
        #expect(adjusted.areaID == first.id)
        #expect(adjusted.remaining == 300)

        let content = WatchComplicationContent(
            snapshot: snapshot, areaID: second.id, pending: [request],
            now: watchDate(2026, 12, 10), calendar: watchCalendar
        )
        #expect(content.remaining == 200)
    }

    @Test func watchPendingExpensesRecolourTheStatus() throws {
        let (snapshot, _, second, hotel) = try pendingSetup()
        func trip(_ amount: Decimal) -> WatchSnapshot {
            snapshot.applying([WatchExpenseRequest(
                amount: amount, budgetID: hotel.id, areaID: second.id, createdAt: watchDate(2026, 12, 10)
            )], calendar: watchCalendar).showing(areaID: second.id)
        }
        #expect(trip(200).status == .orange)
        #expect(trip(300).status == .exhausted)
        #expect(trip(301).status == .exceeded)
        #expect(trip(301).budgets.first?.status == .exceeded)
    }

    @Test func watchPendingExpensesAreNotTakenOffTwiceOrFromAnotherMonth() throws {
        var (snapshot, first, _, _) = try pendingSetup()
        let booked = WatchExpenseRequest(amount: 10, areaID: first.id, createdAt: watchDate(2026, 12, 10))
        let nextMonth = WatchExpenseRequest(amount: 20, areaID: first.id, createdAt: watchDate(2027, 1, 2))
        snapshot.bookedExpenseIDs = [booked.id]
        #expect(snapshot.waiting([booked, nextMonth], calendar: watchCalendar).isEmpty)
        #expect(snapshot.applying([booked, nextMonth], calendar: watchCalendar) == snapshot)

        var queue = WatchExpenseQueue()
        queue.enqueue(booked)
        queue.enqueue(nextMonth)
        let confirmed = queue.confirm([booked.id])
        #expect(confirmed)
        #expect(queue.pending == [nextMonth])
    }

    @Test func watchQueueKeepsRejectedExpensesUntilDismissed() throws {
        var queue = WatchExpenseQueue()
        let request = WatchExpenseRequest(amount: 12.5, createdAt: watchDate(2026, 12, 10))
        queue.enqueue(request, budgetName: "Essen", currencyCode: "EUR")
        queue.apply(WatchExpenseReply(id: request.id, outcome: .rejected))
        #expect(queue.isEmpty)

        var restored = try WatchExpenseQueue.decode(from: queue.jsonData())
        #expect(restored.rejectedEntries.map(\.budgetName) == ["Essen"])
        restored.dismissRejected(request.id)
        #expect(restored.rejectedEntries.isEmpty)

        // Eine gespeicherte Warteschlange der Vorversion.
        let old = Data(#"{"entries":[]}"#.utf8)
        #expect(try WatchExpenseQueue.decode(from: old).rejectedEntries.isEmpty)
    }

    // MARK: - Je Resttag, Reihenfolge, Datenaustausch

    @Test func watchPerRemainingDayMatchesTheOverviewOfThePhone() throws {
        let context = ModelContext(try watchContainer())
        let area = BudgetGroup(name: "Privat", standardMonthlyBudget: 1_000)
        context.insert(area)
        context.insert(FixedCost(
            title: "Miete", amount: 400, anchorDate: watchDate(2026, 12, 20), dayOfMonth: 20, group: area
        ))
        context.insert(Transaction(amount: 160, date: watchDate(2026, 12, 3), group: area))
        try context.save()
        let snapshot = try storeSnapshot(context)

        let figures = DayBudget(
            month: watchDate(2026, 12, 10), now: watchDate(2026, 12, 10), limit: 1_000,
            transactions: try context.fetch(FetchDescriptor<Transaction>()),
            fixedCosts: try context.fetch(FetchDescriptor<FixedCost>()),
            savingsGoals: [], inArea: { $0 === area }, calendar: watchCalendar
        )
        #expect(snapshot.freeForDays == 440)
        #expect(snapshot.areas.first?.freeForDays == 440)
        #expect(snapshot.perRemainingDay(today: watchDate(2026, 12, 10), calendar: watchCalendar)
            == figures.perRemainingDay(today: watchDate(2026, 12, 10)))
        // Am nächsten Tag ohne neuen Stand: nur durch einen Tag weniger.
        #expect(snapshot.perRemainingDay(today: watchDate(2026, 12, 11), calendar: watchCalendar)
            == Decimal(string: "20.95")!)
    }

    @Test func watchBudgetsShowTheTightestFirst() {
        func line(_ name: String, _ limit: Decimal, _ spent: Decimal) -> WatchSnapshot.BudgetLine {
            WatchSnapshot.BudgetLine(
                id: UUID(), name: name, iconName: "cart.fill", colorHex: "#FF9500",
                limit: limit, spent: spent, remaining: limit > 0 ? limit - spent : 0
            )
        }
        var snapshot = sampleSnapshot()
        snapshot.budgets = [
            line("Halb", 100, 50), line("Offen", 0, 80), line("Drüber", 100, 120), line("Knapp", 100, 90)
        ]
        #expect(snapshot.tightestBudgets.map(\.name) == ["Drüber", "Knapp", "Halb", "Offen"])
    }

    /// Alte Uhr mit neuem iPhone und umgekehrt: die neuen Felder sind
    /// zusätzlich, die Version bleibt.
    @Test func watchSnapshotNewFieldsAreOptional() throws {
        let (snapshot, _, _, _) = try pendingSetup()
        #expect(snapshot.version == 1)
        let sent = try WatchSnapshot.decode(from: snapshot.jsonData())
        #expect(sent == snapshot)
        #expect(sent.areas.first?.iconName != nil)

        let old = try WatchMessage.snapshotFromStoredForTests("""
        {"budgets":[],"currencyCode":"EUR","generatedAt":"2026-12-07T10:00:00Z","hasPro":true,\
        "limit":"300","remaining":"100","spent":"200","status":"green","version":1}
        """)
        #expect(old.freeForDays == nil && old.bookedExpenseIDs == nil && old.greenPercent == nil)
        #expect(old.perRemainingDay(today: watchDate(2026, 12, 10), calendar: watchCalendar) == nil)
    }

    @Test @MainActor func watchSnapshotNamesBookedWatchExpenses() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        let request = WatchExpenseRequest(amount: 12, budgetID: phone.food.id)
        phone.transport.onExpense?(request) { _ in }
        await phone.model.answering?.value
        #expect(phone.transport.lastSnapshot?.bookedExpenseIDs == [request.id])
    }

    @Test @MainActor func aWatchExpensePlansTheNotificationsAgain() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        await phone.ask()
        #expect(phone.replans.bookings.isEmpty)
        phone.transport.onExpense?(WatchExpenseRequest(amount: 12, budgetID: phone.food.id)) { _ in }
        await phone.model.answering?.value
        #expect(phone.replans.bookings == [1])
    }

    @Test @MainActor func watchExpenseSentAgainAfterDeletionIsNotBookedAgain() async throws {
        let phone = try Background(container: try watchContainer(), pro: true)
        let context = phone.container.mainContext
        let request = WatchExpenseRequest(amount: 12, budgetID: phone.food.id)
        var outcomes: [WatchExpenseReply.Outcome] = []
        phone.transport.onExpense?(request) { outcomes.append($0.outcome) }
        // Deleting and moving to another area both end the booking's ID.
        for booked in try context.fetch(FetchDescriptor<Transaction>()) { context.delete(booked) }
        try context.save()
        // More expenses than the state for the watch names.
        for _ in 0..<40 {
            phone.transport.onExpense?(WatchExpenseRequest(amount: 1, budgetID: phone.food.id)) { _ in }
        }
        phone.transport.onExpense?(request) { outcomes.append($0.outcome) }
        await phone.model.answering?.value

        #expect(outcomes == [.booked, .duplicate])
        #expect(try context.fetchCount(FetchDescriptor<Transaction>()) == 40)
        #expect(phone.transport.lastSnapshot?.bookedExpenseIDs?.count == 30)
    }

    @Test func watchIntakeAsksToRetryWhenSavingFails() throws {
        let (context, area, food) = try intakeSetup()
        let request = WatchExpenseRequest(amount: 5, budgetID: food.id, areaID: area.id)
        let reply = WatchExpenseIntake.book(request, in: context, repository: FailingRepository())
        #expect(reply.outcome == .later)

        var queue = WatchExpenseQueue()
        queue.enqueue(request)
        queue.markSent(request.id, at: request.createdAt)
        let changed = queue.apply(reply)
        #expect(!changed)
        #expect(queue.entries.map(\.id) == [request.id])
        #expect(queue.rejectedEntries.isEmpty)
    }

    @MainActor
    private struct FailingRepository: TransactionRepository {
        struct Failure: Error {}
        func create(_ draft: TransactionDraft, roundUp: RoundUpContext) throws { throw Failure() }
        func update(_ transaction: Transaction, with draft: TransactionDraft, roundUp: RoundUpContext) throws {
            throw Failure()
        }
        func delete(_ transaction: Transaction) throws -> DeletedTransaction { throw Failure() }
        func restore(_ deleted: DeletedTransaction) throws { throw Failure() }
        func importTransactions(_ drafts: [TransactionDraft], roundUp: RoundUpContext) throws { throw Failure() }
    }

    @Test func watchQueueKeepsEveryRejectedExpense() {
        var queue = WatchExpenseQueue()
        let requests = (1...8).map { WatchExpenseRequest(amount: Decimal($0)) }
        for request in requests {
            queue.enqueue(request)
            queue.apply(WatchExpenseReply(id: request.id, outcome: .rejected))
        }
        #expect(queue.rejectedEntries.map(\.id) == requests.map(\.id))
    }
}

private extension WatchMessage {
    static func snapshotFromStoredForTests(_ json: String) throws -> WatchSnapshot {
        try snapshot(fromData: Data(json.utf8))
    }
}
