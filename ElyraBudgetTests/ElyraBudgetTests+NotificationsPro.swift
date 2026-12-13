import Foundation
import Testing
import UserNotifications
@testable import ElyraBudget

/// Paket E: notifications and the Pro page.
@MainActor
extension ElyraBudgetTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: - E1 shown while the app is open

    @Test func notificationsAreShownWhileTheAppIsOpen() {
        let options = AppNotificationPresenter.foregroundOptions
        #expect(options.contains(.banner))
        #expect(options.contains(.list))
        #expect(options.contains(.sound))
    }

    /// UIKit aborts the app when a notification delegate answers off the main
    /// thread. A response cannot be created in a test, so both methods are
    /// called through Objective-C with stand-ins, which they never read.
    @Test func notificationDelegateAnswersOnTheMainThread() async {
        typealias Answer = @convention(block) @Sendable () -> Void
        typealias Options = @convention(block) @Sendable (UInt) -> Void
        typealias DidReceive = @convention(c) (AnyObject, Selector, AnyObject, AnyObject, @escaping Answer) -> Void
        typealias WillPresent = @convention(c) (AnyObject, Selector, AnyObject, AnyObject, @escaping Options) -> Void
        let presenter = AppNotificationPresenter.shared

        let didReceive = NSSelectorFromString(
            "userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:"
        )
        let tapAnsweredOnMain = await withCheckedContinuation { continuation in
            let call = unsafeBitCast(presenter.method(for: didReceive), to: DidReceive.self)
            call(presenter, didReceive, NSObject(), NSObject()) {
                continuation.resume(returning: Thread.isMainThread)
            }
        }
        #expect(tapAnsweredOnMain)

        let willPresent = NSSelectorFromString(
            "userNotificationCenter:willPresentNotification:withCompletionHandler:"
        )
        let foregroundAnswer = await withCheckedContinuation { continuation in
            let call = unsafeBitCast(presenter.method(for: willPresent), to: WillPresent.self)
            call(presenter, willPresent, NSObject(), NSObject()) { options in
                continuation.resume(returning: (onMain: Thread.isMainThread, options: options))
            }
        }
        #expect(foregroundAnswer.onMain)
        #expect(foregroundAnswer.options == AppNotificationPresenter.foregroundOptions.rawValue)
    }

    // MARK: - E2 permission

    @Test func defaultSwitchesAskForPermission() {
        #expect(NotificationPreferences(settings: nil).wantsNotifications(fixedCosts: []))

        let silent = UserSettings()
        silent.budgetNotificationsEnabled = false
        silent.savingsGoalCompletionNotificationsEnabled = false
        silent.automaticBookingFailureNotificationsEnabled = false
        silent.overdueFixedCostNotificationsEnabled = false
        let preferences = NotificationPreferences(settings: silent)
        #expect(!preferences.wantsNotifications(fixedCosts: []))

        // A manual fixed cost with its reminder wants permission too.
        let rent = FixedCost(title: "Miete", amount: 800, automaticBooking: false, reminderEnabled: true)
        #expect(preferences.wantsNotifications(fixedCosts: [rent]))
        let automatic = FixedCost(title: "Strom", amount: 80, automaticBooking: true, reminderEnabled: true)
        #expect(!preferences.wantsNotifications(fixedCosts: [automatic]))
    }

    @Test func deniedPermissionIsShownInTheSettings() {
        #expect(NotificationPermission(.denied) == .denied)
        #expect(NotificationPermission(.denied).hint != nil)
        #expect(NotificationPermission(.notDetermined) == .notAsked)
        #expect(NotificationPermission(.notDetermined).hint != nil)
        #expect(NotificationPermission(.authorized).hint == nil)
        #expect(NotificationPermission(.provisional).hint == nil)
    }

    // MARK: - E3 switches take effect at once

    @Test func changingASwitchChangesThePlanKey() {
        let profile = UserSettings()
        let before = NotificationPreferences(settings: profile)
        profile.dailyDigestNotificationsEnabled.toggle()
        #expect(NotificationPreferences(settings: profile) != before)

        profile.dailyDigestNotificationsEnabled.toggle()
        profile.notificationQuietHoursStart = 21
        #expect(NotificationPreferences(settings: profile) != before)
    }

    @Test func plansRunOneAfterTheOther() async {
        // An own queue: the app's one may be waiting behind the host app's
        // question for permission, which nobody answers in a test run.
        let runs = SerialRuns()
        var order: [Int] = []
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            runs.enqueue {
                try? await Task.sleep(for: .milliseconds(50))
                order.append(1)
            }
            runs.enqueue {
                order.append(2)
            }
            runs.enqueue {
                done.resume()
            }
        }
        #expect(order == [1, 2])
    }

    // MARK: - E4 savings reminders

    private func monthlyGoal(target: Decimal?, saved: Decimal = 0) -> SavingsGoal {
        let goal = SavingsGoal(
            name: "Urlaub",
            targetAmount: target,
            contributionAmount: 100,
            frequency: .monthly,
            anchorDate: moment(2026, 1, 15),
            automaticBooking: true
        )
        goal.dayOfMonth = 15
        if saved > 0 {
            goal.contributions = [SavingsContribution(amount: saved, date: moment(2026, 1, 15), goal: goal)]
        }
        return goal
    }

    @Test func aReachedGoalHasNoMoreContributionReminders() {
        let goal = monthlyGoal(target: 500, saved: 500)
        let reminders = NotificationPlanning.savingsReminders(
            goals: [goal], transactions: [], now: moment(2026, 3, 1), calendar: utc
        )
        #expect(reminders.isEmpty)
    }

    @Test func remindersStopWhenTheTargetWillBeReached() {
        // 250 left at 100 each: three more contributions, the last one smaller.
        let goal = monthlyGoal(target: 350, saved: 100)
        let booked = Transaction(title: "Urlaub", amount: 100, type: .expense)
        booked.savingsGoalID = goal.id
        booked.savingsGoalOccurrenceDate = moment(2026, 1, 15)
        let reminders = NotificationPlanning.savingsReminders(
            goals: [goal], transactions: [booked], now: moment(2026, 1, 20), calendar: utc
        )
        #expect(reminders.count == 3)
        #expect(reminders.first?.occurrence == utc.startOfDay(for: moment(2026, 2, 15)))
    }

    @Test func aSkippedContributionHasNoReminder() {
        let goal = monthlyGoal(target: nil)
        goal.skippedOccurrences = SkippedOccurrences.adding(moment(2026, 2, 15), to: "", calendar: utc)
        let reminders = NotificationPlanning.savingsReminders(
            goals: [goal], transactions: [], now: moment(2026, 1, 20), calendar: utc
        )
        let days = reminders.map { utc.component(.month, from: $0.occurrence) }
        #expect(!days.contains(2))
        #expect(days.contains(3))
        #expect(reminders.allSatisfy { utc.component(.hour, from: $0.reminder) == 9 })
    }

    // MARK: - E5 daily digest and refunds

    @Test func theDailyDigestIsNotPlannedForTomorrow() {
        let afternoon = moment(2026, 12, 4, 15)
        #expect(NotificationPlanning.dailyDigestDate(now: afternoon, calendar: utc) == moment(2026, 12, 4, 18))
        #expect(NotificationPlanning.dailyDigestDate(now: moment(2026, 12, 4, 18, 30), calendar: utc) == nil)

        // Quiet hours from five in the afternoon would push it to tomorrow.
        let early = QuietHours(isEnabled: true, start: 17, end: 7)
        #expect(NotificationPlanning.dailyDigestDate(now: afternoon, calendar: utc, quietHours: early) == nil)
    }

    @Test func summariesSubtractRefunds() {
        let spending = Transaction(title: "Schuhe", amount: 120, type: .expense)
        let refund = Transaction(title: "Rückgabe", amount: 50, type: .refund)
        let income = Transaction(title: "Gehalt", amount: 2_000, type: .income)
        #expect(NotificationPlanning.netExpenses([spending, refund, income]) == 70)

        let bigRefund = Transaction(title: "Rückgabe", amount: 200, type: .refund)
        #expect(NotificationPlanning.netExpenses([spending, bigRefund]) == 0)
    }

    // MARK: - E6 pause

    @Test func remindersComeBackAfterThePause() {
        let now = moment(2026, 1, 10)
        let cost = FixedCost(
            title: "Fitnessstudio", amount: 30, frequency: .monthly,
            anchorDate: moment(2025, 12, 1), dayOfMonth: 1,
            automaticBooking: false, reminderEnabled: true
        )
        cost.isPaused = true
        cost.pauseUntil = moment(2026, 3, 15)

        let dates = FixedCostNotificationScheduler.plannedRequests(
            fixedCosts: [cost], transactions: [], now: now, calendar: utc, quietHours: .off
        ).map(\.date)
        #expect(!dates.isEmpty)
        #expect(dates.allSatisfy { $0 > moment(2026, 3, 15, 23) })
        #expect(dates.first == moment(2026, 4, 1, 9))

        // Paused without an end: nothing.
        cost.pauseUntil = nil
        #expect(FixedCostNotificationScheduler.plannedRequests(
            fixedCosts: [cost], transactions: [], now: now, calendar: utc, quietHours: .off
        ).isEmpty)
    }

    // MARK: - E8 smaller topics

    @Test func quietHoursMoveScheduledReminders() {
        let night = QuietHours(isEnabled: true, start: 22, end: 7)
        #expect(night.contains(hour: 23) && night.contains(hour: 3))
        #expect(!night.contains(hour: 7) && !night.contains(hour: 12))
        #expect(night.deliveryDate(for: moment(2026, 12, 4, 23), calendar: utc) == moment(2026, 12, 5, 7))
        #expect(night.deliveryDate(for: moment(2026, 12, 4, 3), calendar: utc) == moment(2026, 12, 4, 7))
        #expect(night.deliveryDate(for: moment(2026, 12, 4, 12), calendar: utc) == moment(2026, 12, 4, 12))

        let morning = QuietHours(isEnabled: true, start: 6, end: 10)
        let reminder = FixedCostNotificationScheduler.reminderDate(
            for: moment(2026, 12, 10, 0), now: moment(2026, 12, 4), calendar: utc, quietHours: morning
        )
        #expect(reminder == moment(2026, 12, 10, 10))
        #expect(!QuietHours.off.contains(hour: 23))
        #expect(!QuietHours(isEnabled: true, start: 5, end: 5).contains(hour: 5))
    }

    @Test func quietHoursAreStoredForTheSchedulers() {
        let name = "elyra.tests.quiet.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        // Nothing stored yet: the values of a new profile.
        #expect(QuietHours.stored(in: defaults) == QuietHours())
        let custom = QuietHours(isEnabled: false, start: 20, end: 8)
        custom.store(in: defaults)
        #expect(QuietHours.stored(in: defaults) == custom)
    }

    @Test func withoutAProfileTheDefaultsOfANewProfileApply() {
        let preferences = NotificationPreferences(settings: nil)
        let fresh = UserSettings()
        #expect(preferences.savingsContributions == fresh.savingsContributionNotificationsEnabled)
        #expect(preferences.monthlySummary == fresh.monthlySummaryNotificationsEnabled)
        #expect(preferences.forecastRisks == fresh.forecastRiskNotificationsEnabled)
        #expect(!preferences.savingsContributions && !preferences.monthlySummary && !preferences.forecastRisks)
        #expect(preferences.budget && preferences.overdueFixedCosts)
        #expect(preferences.quietHours == QuietHours(isEnabled: true, start: 22, end: 7))
    }

    @Test func crossingTwoThresholdsAtOnceGivesOneWarning() {
        let name = "elyra.tests.notifications.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let group = BudgetGroup(name: "Haushalt")
        let budget = Budget(name: "Essen", limit: 100, group: group)
        let spending = Transaction(title: "Großeinkauf", amount: 130, type: .expense, budget: budget, group: group)
        spending.date = now

        let due = NotificationPlanning.dueBudgetWarnings(
            budgets: [budget], transactions: [spending],
            defaultThresholds: (70, 100), now: now, calendar: .current, defaults: defaults
        )
        #expect(due.count == 1)
        #expect(due.first?.threshold == group.orangeBudgetThreshold)
        #expect(due.first?.coveredKeys.count == 2)

        for key in due.first?.coveredKeys ?? [] { defaults.set(true, forKey: key) }
        #expect(NotificationPlanning.dueBudgetWarnings(
            budgets: [budget], transactions: [spending],
            defaultThresholds: (70, 100), now: now, calendar: .current, defaults: defaults
        ).isEmpty)
    }

    private func expense(_ amount: Decimal, on date: Date, createdAt: Date? = nil) -> Transaction {
        let transaction = Transaction(title: "Ausgabe", amount: amount, date: date, type: .expense)
        transaction.createdAt = createdAt ?? date
        return transaction
    }

    @Test func unusualExpensesNeedAHistoryAndNoFixedHundred() {
        let now = moment(2026, 12, 4)
        // Without earlier expenses nothing is unusual, not even 150.
        let lonely = expense(150, on: now)
        #expect(NotificationPlanning.unusualExpenses(transactions: [lonely], now: now, calendar: utc).isEmpty)

        // Twelve small expenses of 20 in the months before.
        let history = (1...12).map { expense(20, on: moment(2026, 11 - ($0 % 5), 3 + $0)) }
        let moderate = expense(60, on: now)
        let new = expense(150, on: now)
        let found = NotificationPlanning.unusualExpenses(
            transactions: history + [moderate, new], now: now, calendar: utc
        )
        #expect(found.count == 2)
        #expect(found.contains { $0 === moderate })

        // Entered long ago, for example before the notice was switched on.
        let old = expense(150, on: moment(2026, 12, 1), createdAt: moment(2026, 11, 20))
        #expect(NotificationPlanning.unusualExpenses(
            transactions: history + [old], now: now, calendar: utc
        ).isEmpty)
    }

    @Test func namesAreListedInGerman() {
        #expect(NotificationPlanning.listed(["Essen"]) == "Essen")
        #expect(NotificationPlanning.listed(["Essen", "Kino"]) == "Essen und Kino")
        #expect(NotificationPlanning.listed(["Essen", "Kino", "Reisen"]) == "Essen, Kino und Reisen")
        #expect(NotificationPlanning.listed([]) == "")
    }

    // MARK: - E7 Pro page

    @Test func proPageShowsLoadingFailureAndRetryInsteadOfASpinner() {
        #expect(ProAccessManager.offerState(isLoading: true, hasSelectedProduct: false, loadError: nil) == .loading)
        #expect(ProAccessManager.offerState(isLoading: false, hasSelectedProduct: true, loadError: nil) == .available)
        // Not loading and nothing there: a failure the page can retry, never an endless spinner.
        #expect(ProAccessManager.offerState(isLoading: false, hasSelectedProduct: false, loadError: nil)
            == .failed(ProAccessManager.unavailableMessage))
        #expect(ProAccessManager.offerState(isLoading: false, hasSelectedProduct: false, loadError: "Offline")
            == .failed("Offline"))
    }

    @Test func restoringAlwaysSaysWhatItFound() {
        #expect(ProAccessManager.restoreMessage(hasPro: true, failure: nil) == "Pro ist freigeschaltet.")
        #expect(ProAccessManager.restoreMessage(hasPro: true, failure: "Fehler") == "Pro ist freigeschaltet.")
        #expect(ProAccessManager.restoreMessage(hasPro: false, failure: nil).contains("kein Kauf"))
        #expect(ProAccessManager.restoreMessage(hasPro: false, failure: "Keine Verbindung.").hasSuffix("Keine Verbindung."))
    }
}
