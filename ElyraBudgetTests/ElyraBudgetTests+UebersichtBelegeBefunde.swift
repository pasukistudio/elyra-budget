import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Übersicht, Buchungen, Budgets, Export und Belege.
@MainActor
extension ElyraBudgetTests {
    private func paketGContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func roundUpContext(_ context: ModelContext) throws -> RoundUpContext {
        RoundUpContext(
            savingsGoals: try context.fetch(FetchDescriptor<SavingsGoal>()),
            contributions: try context.fetch(FetchDescriptor<SavingsContribution>())
        )
    }

    private func areaDraft(for group: BudgetGroup, roundUp: Bool) -> BudgetGroupDraft {
        BudgetGroupDraft(
            name: group.name, iconName: group.iconName, iconColorHex: group.iconColorHex,
            standardMonthlyBudget: group.standardMonthlyBudget,
            greenBudgetThreshold: group.greenBudgetThreshold,
            orangeBudgetThreshold: group.orangeBudgetThreshold,
            monthStart: Calendar.current.dateInterval(of: .month, for: .now)!.start,
            monthlyOverride: nil, roundUpTransactionsEnabled: roundUp
        )
    }

    private func expenseDraft(_ amount: String, group: BudgetGroup?, title: String = "Kaffee") -> TransactionDraft {
        TransactionDraft(
            title: title, amount: Decimal(string: amount)!, date: .now, note: "",
            type: .expense, budget: nil, group: group
        )
    }

    // MARK: - G2 Belegnamen

    /// Every form the app has written: file import, camera, old test data.
    private nonisolated static let oldReceiptNames = [
        "3F2504E0-4F89-11D3-9A0C-0305E82C3301-Rechnung März.pdf",
        "3F2504E0-4F89-11D3-9A0C-0305E82C3301-Beleg-2026-08-16.jpg",
        "3F2504E0-4F89-11D3-9A0C-0305E82C3301-Kassenbon (1).PNG",
        "3F2504E0-4F89-11D3-9A0C-0305E82C3301-Quittung: Bäckerei.heic",
        "beleg.jpg",
        "..beleg.pdf",
        "Beleg..jpg"
    ]

    @Test(arguments: oldReceiptNames)
    func receiptNamesTheAppWroteStayValid(name: String) throws {
        #expect(TransactionReceiptService.isSafeFilename(name))
        #expect(TransactionReceiptService.safeFilename(name) == name)
        let url = try #require(TransactionReceiptService.url(for: name))
        #expect(url.lastPathComponent == name)
        #expect(url.deletingLastPathComponent().lastPathComponent == "TransactionReceipts")
    }

    @Test(arguments: ["", ".", "..", "../x.jpg", "../../Library/Preferences/x.plist", "a/b.pdf", "/etc/passwd", "x\0y.jpg"])
    func receiptNamesThatLeaveTheFolderAreRefused(name: String) throws {
        #expect(!TransactionReceiptService.isSafeFilename(name))
        #expect(TransactionReceiptService.url(for: name) == nil)
        #expect(TransactionReceiptService.data(for: name) == nil)
        let safe = TransactionReceiptService.safeFilename(name)
        #expect(TransactionReceiptService.isSafeFilename(safe))
    }

    @Test func temporaryReceiptCopyStaysInItsFolder() throws {
        let url = try TransactionReceiptService.temporaryURL(for: "../../ausbruch.jpg", data: Data([1, 2]))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(url.deletingLastPathComponent().lastPathComponent == "ElyraBudgetReceipts")
        #expect(url.lastPathComponent == "..-..-ausbruch.jpg")
    }

    @Test func temporaryReceiptCopyIsNotWrittenTwiceButFollowsNewContent() throws {
        let name = "\(UUID().uuidString)-beleg.pdf"
        let url = try TransactionReceiptService.temporaryURL(for: name, data: Data([1, 2]))
        defer { try? FileManager.default.removeItem(at: url) }
        let first = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 0.05)
        _ = try TransactionReceiptService.temporaryURL(for: name, data: Data([1, 2]))
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date == first)
        // Other content of another size is written.
        _ = try TransactionReceiptService.temporaryURL(for: name, data: Data([1, 2, 3]))
        #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
    }

    @Test func backupKeepsOldReceiptNamesAndDefusesPaths() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let names = Self.oldReceiptNames + ["../../ausbruch.pdf"]
        for name in names {
            let transaction = Transaction(title: name, amount: 5)
            transaction.receiptFilename = name
            transaction.receiptData = Data([1, 2, 3])
            context.insert(transaction)
        }
        try context.save()

        let data = try ElyraBudgetBackupService.exportData(from: context)
        try ElyraBudgetBackupService.importData(data, into: context)

        let restored = try context.fetch(FetchDescriptor<Transaction>())
        let byTitle = Dictionary(uniqueKeysWithValues: restored.map { ($0.title, $0) })
        for name in Self.oldReceiptNames {
            #expect(byTitle[name]?.receiptFilename == name)
            #expect(byTitle[name]?.receiptData == Data([1, 2, 3]))
        }
        #expect(byTitle["../../ausbruch.pdf"]?.receiptFilename == "..-..-ausbruch.pdf")
        #expect(byTitle["../../ausbruch.pdf"]?.receiptData == Data([1, 2, 3]))
    }

    // MARK: - G9 Belegdateien

    @Test func deletingABookingRemovesItsReceiptFile() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let photo = try TransactionReceiptService.importPhoto(Data("kein Bild".utf8))
        let url = try #require(TransactionReceiptService.url(for: photo.filename))
        #expect(FileManager.default.fileExists(atPath: url.path))

        var draft = expenseDraft("4", group: nil)
        draft.receiptFilename = photo.filename
        draft.receiptData = photo.data
        try repository.create(draft, roundUp: roundUpContext(context))
        try repository.create(draft, roundUp: roundUpContext(context))
        let bookings = try context.fetch(FetchDescriptor<Transaction>())
        #expect(bookings.count == 2)

        // Another booking still refers to the file, so it stays.
        try repository.delete(bookings[0])
        #expect(FileManager.default.fileExists(atPath: url.path))

        try repository.delete(bookings[1])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func replacingAReceiptRemovesTheOldFile() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let old = try TransactionReceiptService.importPhoto(Data("alt".utf8))
        let new = try TransactionReceiptService.importPhoto(Data("neu".utf8))
        let oldURL = try #require(TransactionReceiptService.url(for: old.filename))
        let newURL = try #require(TransactionReceiptService.url(for: new.filename))
        defer { TransactionReceiptService.removeFile(named: new.filename) }

        var draft = expenseDraft("4", group: nil)
        draft.receiptFilename = old.filename
        draft.receiptData = old.data
        try repository.create(draft, roundUp: roundUpContext(context))
        let booking = try #require(context.fetch(FetchDescriptor<Transaction>()).first)

        draft.receiptFilename = new.filename
        draft.receiptData = new.data
        try repository.update(booking, with: draft, roundUp: roundUpContext(context))

        #expect(!FileManager.default.fileExists(atPath: oldURL.path))
        #expect(FileManager.default.fileExists(atPath: newURL.path))
        #expect(booking.receiptFilename == new.filename)
    }

    // MARK: - G1 Aufrundung

    @Test func switchingRoundUpOnLeavesExistingBookingsAlone() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let old = Transaction(title: "Alt", amount: Decimal(string: "4.30")!, group: group)
        context.insert(old)
        try context.save()

        try SwiftDataBudgetGroupRepository(modelContext: context).save(
            areaDraft(for: group, roundUp: true), to: group,
            roundUp: RoundUpActivationContext(savingsGoals: [])
        )
        #expect(group.roundUpTransactionsEnabled)
        #expect(old.amount == Decimal(string: "4.30"))
        #expect(old.roundUpOriginalAmount == nil)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)

        // The start-up repair leaves it alone as well.
        try TransactionRoundUpService.applyAllIfNeeded(
            transactions: [old], groups: [group],
            savingsGoals: try context.fetch(FetchDescriptor<SavingsGoal>()),
            contributions: [], modelContext: context
        )
        #expect(old.amount == Decimal(string: "4.30"))

        // New bookings are rounded.
        try SwiftDataTransactionRepository(modelContext: context)
            .create(expenseDraft("2.40", group: group, title: "Neu"), roundUp: roundUpContext(context))
        let new = try #require(context.fetch(FetchDescriptor<Transaction>()).first { $0.title == "Neu" })
        #expect(new.amount == 3)
        #expect(new.roundUpOriginalAmount == Decimal(string: "2.40"))
    }

    @Test func roundUpCanBeSwitchedOffAndKeepsWhatWasSaved() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        group.roundUpTransactionsEnabled = true
        context.insert(group)
        let transactions = SwiftDataTransactionRepository(modelContext: context)
        try transactions.create(expenseDraft("4.30", group: group, title: "Vorher"), roundUp: roundUpContext(context))
        let before = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(before.amount == 5)

        try SwiftDataBudgetGroupRepository(modelContext: context).save(
            areaDraft(for: group, roundUp: false), to: group,
            roundUp: RoundUpActivationContext(savingsGoals: [])
        )
        #expect(!group.roundUpTransactionsEnabled)
        #expect(before.amount == 5)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).count == 1)

        try transactions.create(expenseDraft("2.40", group: group, title: "Nachher"), roundUp: roundUpContext(context))
        let after = try #require(context.fetch(FetchDescriptor<Transaction>()).first { $0.title == "Nachher" })
        #expect(after.amount == Decimal(string: "2.40"))
        #expect(after.roundUpSavingsContributionID == nil)
    }

    @Test func editingTheAmountAfterSwitchingOffDropsTheOldDifference() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        group.roundUpTransactionsEnabled = true
        context.insert(group)
        let repository = SwiftDataTransactionRepository(modelContext: context)
        try repository.create(expenseDraft("4.30", group: group), roundUp: roundUpContext(context))
        let booking = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        group.roundUpTransactionsEnabled = false

        try repository.update(booking, with: expenseDraft("6.10", group: group), roundUp: roundUpContext(context))

        #expect(booking.amount == Decimal(string: "6.10"))
        #expect(booking.roundUpSavingsContributionID == nil)
        #expect(booking.roundUpOriginalAmount == nil)
        #expect(try context.fetch(FetchDescriptor<SavingsContribution>()).isEmpty)
    }

    // MARK: - G3 Export

    @Test func csvExportOpensInGermanExcel() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        let transaction = Transaction(title: "Miete März", amount: Decimal(string: "1234.5")!, date: date)
        context.insert(transaction)

        let url = try TransactionExportService.write(
            transactions: [transaction], month: date, currencyCode: "EUR", format: .csv
        )
        let data = try Data(contentsOf: url)
        #expect(Array(data.prefix(3)) == [0xEF, 0xBB, 0xBF])
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains(";1234,50;EUR;"))
        #expect(text.contains("Miete März"))

        // The app reads its own export back.
        let rows = try TransactionImportService.parse(data: data).rows
        #expect(rows.count == 1)
        #expect(rows.first?.amount == Decimal(string: "1234.5"))
        #expect(rows.first?.title == "Miete März")
    }

    @Test(arguments: [("-5", "-5,00"), ("0.1", "0,10"), ("1234567.891", "1234567,89"), ("0", "0,00")])
    func csvExportAmountUsesDecimalComma(value: String, expected: String) {
        #expect(TransactionExportService.exportAmount(Decimal(string: value)!, dialect: .german) == expected)
    }

    // MARK: - G4 Statistik

    @Test func statisticsCountLikeTheOverview() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let home = BudgetGroup(name: "Haushalt")
        let work = BudgetGroup(name: "Arbeit")
        let food = Budget(name: "Essen", group: home)
        let otherFood = Budget(name: "Essen", group: work)
        let rent = Budget(name: "Wohnen", includesFixedCosts: false, group: home)
        [home, work].forEach(context.insert)
        [food, otherFood, rent].forEach(context.insert)

        let lunch = Transaction(title: "Mittag", amount: 30, budget: food, group: home)
        let canteen = Transaction(title: "Kantine", amount: 10, budget: otherFood, group: work)
        let refund = Transaction(title: "Pfand", amount: 5, type: .refund, budget: food, group: home)
        let fixed = Transaction(title: "Miete", amount: 800, budget: rent, group: home)
        fixed.fixedCostID = UUID()
        let covered = Transaction(title: "Urlaub", amount: 100, group: home)
        covered.savingsGoalCoveredAmount = 60
        let salary = Transaction(title: "Gehalt", amount: 2_000, type: .income, group: home)
        let all = [lunch, canteen, refund, fixed, covered, salary]
        all.forEach(context.insert)

        let summary = AnalyticsSummary(transactions: all)
        let overviewUsed = all.reduce(Decimal.zero) { $0 + ($1.budget?.budgetImpact(for: $1) ?? $1.budgetImpact) }
        #expect(summary.spent == overviewUsed)
        #expect(summary.spent == Decimal(75))
        #expect(summary.income == 2_000)
        #expect(summary.refunds == 5)
        #expect(summary.categories.reduce(Decimal.zero) { $0 + $1.amount } == summary.spent)
        #expect(Set(summary.categories.map(\.name)) == ["Essen (Haushalt)", "Essen (Arbeit)", "Ohne Budget"])
        #expect(!summary.categories.contains { $0.name.hasPrefix("Wohnen") })
    }

    // MARK: - G5 Budget-Detail

    @Test func budgetFiguresAddUp() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let budget = Budget(name: "Wohnen", limit: 500, includesFixedCosts: false)
        context.insert(budget)
        let rent = Transaction(title: "Miete", amount: 400, budget: budget)
        rent.fixedCostID = UUID()
        let lamp = Transaction(title: "Lampe", amount: 50, budget: budget)
        let refund = Transaction(title: "Rückgabe", amount: 20, type: .refund, budget: budget)
        let paint = Transaction(title: "Farbe", amount: 30, budget: budget)
        paint.savingsGoalCoveredAmount = 10
        let rows = [rent, lamp, refund, paint]
        rows.forEach(context.insert)

        let figures = BudgetMonthFigures(budget: budget, transactions: rows)
        #expect(figures.countedExpenses == 70)
        #expect(figures.refunds == 20)
        #expect(figures.occupied == 50)
        #expect(figures.notCounted == 410)
        #expect(figures.occupied == rows.reduce(Decimal.zero) { $0 + budget.budgetImpact(for: $1) })
    }

    // MARK: - G6 Archivierte Budgets

    @Test func archivedBudgetKeepsCountingForThePast() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let budget = Budget(name: "Reise", limit: 300)
        context.insert(budget)
        let march = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10))!
        let may = calendar.date(from: DateComponents(year: 2026, month: 5, day: 10))!
        let july = calendar.date(from: DateComponents(year: 2026, month: 7, day: 10))!
        context.insert(Transaction(title: "Hotel", amount: 120, date: july, budget: budget))

        try SwiftDataBudgetRepository(modelContext: context).archive(budget)
        let april = calendar.date(from: DateComponents(year: 2026, month: 4, day: 15))!
        budget.archivedAt = april

        #expect(budget.countsTowardsLimit(in: march))
        #expect(budget.countsTowardsLimit(in: april))
        #expect(!budget.countsTowardsLimit(in: may))
        // Bookings dated after the archiving still bring their limit along.
        #expect(budget.countsTowardsLimit(in: july))

        // Archived before the date was recorded: the last change stands in.
        budget.archivedAt = nil
        budget.updatedAt = april
        #expect(budget.countsTowardsLimit(in: april))
        #expect(!budget.countsTowardsLimit(in: may))

        budget.isArchived = false
        #expect(budget.countsTowardsLimit(in: may))
    }

    // MARK: - G7 Zeitzone

    @Test func monthValueStaysInItsMonthInEveryTimeZone() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        group.standardMonthlyBudget = 1_000
        context.insert(group)
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let december = berlin.date(from: DateComponents(year: 2026, month: 12, day: 1))!

        let stored = SwiftDataBudgetGroupRepository.storedMonthStart(for: december, calendar: berlin)
        let allocation = BudgetGroupMonthlyAllocation(monthStart: december, amount: 1_400, group: group)
        allocation.monthStart = stored
        context.insert(allocation)

        for identifier in ["Pacific/Honolulu", "America/New_York", "Europe/London", "Europe/Berlin", "Asia/Tokyo", "Pacific/Kiritimati"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: identifier)!
            let mid = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15))!
            let november = calendar.date(from: DateComponents(year: 2026, month: 11, day: 15))!
            #expect(group.monthlyBudget(for: mid, calendar: calendar) == 1_400, "\(identifier)")
            #expect(group.monthlyBudget(for: november, calendar: calendar) == 1_000, "\(identifier)")
        }
    }

    // MARK: - G8 Monatsbudget

    @Test func savingTheStandardAmountDoesNotFreezeTheMonth() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        group.standardMonthlyBudget = 1_000
        context.insert(group)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)

        try repository.saveMonthlyBudgets([(group: group, change: .month(1_000, standard: group.standardMonthlyBudget))], month: .now)
        #expect(group.monthlyAllocation(for: .now) == nil)

        try repository.saveMonthlyBudgets([(group: group, change: .month(1_200, standard: group.standardMonthlyBudget))], month: .now)
        #expect(group.monthlyAllocation(for: .now)?.amount == 1_200)

        // Back to the standard: the month follows it again.
        try repository.saveMonthlyBudgets([(group: group, change: .month(1_000, standard: group.standardMonthlyBudget))], month: .now)
        #expect(group.monthlyAllocation(for: .now) == nil)
        group.standardMonthlyBudget = 1_100
        #expect(group.monthlyBudget(for: .now) == 1_100)
    }

    // MARK: - G10 Import-Vorschau

    @Test func importPreviewFindsBookingsThatAlreadyExist() throws {
        let container = try paketGContainer()
        let context = container.mainContext
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 9))!
        let existing = Transaction(title: "Bäcker", amount: Decimal(string: "3.20")!, date: date)
        context.insert(existing)
        let csv = "Datum;Titel;Typ;Betrag\n07.03.2026;bäcker;Ausgabe;3,20\n07.03.2026;Bäcker;Ausgabe;4,20\n08.03.2026;Bäcker;Ausgabe;3,20\n"
        let rows = try TransactionImportService.parse(data: Data(csv.utf8)).rows

        let duplicates = TransactionImportService.likelyDuplicates(rows, existing: [existing])
        #expect(duplicates == [rows[0].id])
    }

    // MARK: - G11 Import-Formate

    @Test(arguments: [("12,50-", "-12.50"), ("1.234,56-", "-1234.56"), ("−48,60 €", "-48.60"), ("+5", "5")])
    func amountParserReadsBankNotation(text: String, expected: String) {
        #expect(AmountParser.parse(text) == Decimal(string: expected, locale: Locale(identifier: "en_US_POSIX")))
    }

    @Test(arguments: ["5-3", "1,00-2", "--5", "5+"])
    func amountParserRejectsSignsInTheMiddle(text: String) {
        #expect(AmountParser.parse(text) == nil)
    }

    @Test func importReadsShortAndTwoDigitYearDates() throws {
        let csv = "Datum;Titel;Betrag\n07.03.26;Kurz;-1,00\n7.3.2026;Ohne Null;-2,00\n2026-03-07;ISO;-3,00\n"
        let rows = try TransactionImportService.parse(data: Data(csv.utf8)).rows
        #expect(rows.count == 3)
        for row in rows {
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: row.date)
            #expect(parts.year == 2026 && parts.month == 3 && parts.day == 7, "\(row.title)")
        }
    }
}
