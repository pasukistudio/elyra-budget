import Foundation
import SwiftData
import SwiftUI
import os

// Automatische Buchungen, Migrationen und Benachrichtigungen beim Start.
extension ContentView {
    func processAutomaticFixedCosts() {
        do {
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: fixedCosts,
                savingsGoals: savingsGoals,
                transactions: transactions,
                modelContext: modelContext
            )
        } catch {
            AppLogger.persistence.error(
                "Automatische Fixkosten konnten nicht gebucht werden: \(error)"
            )
            Task {
                await AppNotificationScheduler.scheduleAutomaticBookingFailure(
                    message: String(localized: "Eine automatische Fixkostenbuchung konnte nicht erstellt werden."),
                    enabled: notificationPlanKey.bookingFailures
                )
            }
        }
    }

    func removeDuplicateRecords() {
        do {
            try DuplicateRecordCleaner.run(in: modelContext)
        } catch {
            AppLogger.persistence.error("Doppelte Datensätze konnten nicht bereinigt werden: \(error)")
        }
    }

    func processRoundUps() {
        do {
            let allTransactions = try modelContext.fetch(FetchDescriptor<Transaction>())
            let allContributions = try modelContext.fetch(FetchDescriptor<SavingsContribution>())
            try TransactionRoundUpService.applyAllIfNeeded(
                transactions: allTransactions,
                groups: budgetGroups,
                savingsGoals: savingsGoals,
                contributions: allContributions,
                modelContext: modelContext
            )
        } catch {
            AppLogger.persistence.error("Buchungen konnten nicht aufgerundet werden: \(error)")
        }
    }

    func migrateLocalReceiptsToSyncableData() {
        var changed = false
        for transaction in transactions where transaction.receiptData == nil {
            guard let filename = transaction.receiptFilename,
                  let data = TransactionReceiptService.data(for: filename) else { continue }
            transaction.receiptData = data
            transaction.updatedAt = .now
            changed = true
        }
        guard changed else { return }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            AppLogger.persistence.error("Belegdaten konnten nicht synchronisiert werden: \(error)")
        }
    }

    func applyQuieterNotificationDefaultsIfNeeded() {
        let key = "elyraBudget.notificationDefaults.v2Applied"
        guard !UserDefaults.standard.bool(forKey: key),
              let settings = userSettings.first else {
            return
        }

        // Keep important warnings active, while disabling noisy optional alerts.
        settings.savingsContributionNotificationsEnabled = false
        settings.monthlySummaryNotificationsEnabled = false
        settings.forecastRiskNotificationsEnabled = false
        settings.syncRecoveryNotificationsEnabled = false
        settings.unusualExpenseNotificationsEnabled = false
        settings.updatedAt = .now

        do {
            try modelContext.save()
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            modelContext.rollback()
            AppLogger.persistence.error(
                "Benachrichtigungseinstellungen konnten nicht angepasst werden: \(error)"
            )
        }
    }

    func processAutomaticSavingsGoals() {
        do {
            try SavingsGoalScheduler.processAutomaticBookings(
                goals: savingsGoals,
                transactions: transactions,
                modelContext: modelContext
            )
        } catch {
            AppLogger.persistence.error(
                "Automatische Sparbuchungen konnten nicht gebucht werden: \(error)"
            )
            Task {
                await AppNotificationScheduler.scheduleAutomaticBookingFailure(
                    message: String(localized: "Eine automatische Sparbuchung konnte nicht erstellt werden."),
                    enabled: notificationPlanKey.bookingFailures
                )
            }
        }
    }

    /// What the notifications depend on besides the data. A change plans them
    /// again right away, not only when the app comes back to the foreground.
    var notificationPlanKey: NotificationPreferences {
        NotificationPreferences(settings: userSettings.first)
    }

    func rescheduleAppNotifications() {
        // The question for permission waits until the onboarding is done.
        let asksForPermission = !showingOnboarding
            && notificationPlanKey.wantsNotifications(fixedCosts: fixedCosts)
        AppNotificationScheduler.enqueue {
            if asksForPermission {
                _ = await FixedCostNotificationScheduler.requestAuthorizationIfNeeded()
            }
            var currentBudgets = budgets
            var currentTransactions = transactions
            do {
                currentBudgets = try modelContext.fetch(
                    FetchDescriptor<Budget>(sortBy: [SortDescriptor(\.sortOrder)])
                )
                currentTransactions = try modelContext.fetch(
                    FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date)])
                )
            } catch {
                AppLogger.persistence.error(
                    "Aktuelle Daten für Benachrichtigungen konnten nicht geladen werden: \(error)"
                )
            }
            await AppNotificationScheduler.reschedule(
                fixedCosts: fixedCosts,
                savingsGoals: savingsGoals,
                budgets: currentBudgets,
                transactions: currentTransactions,
                settings: userSettings.first,
                includesForecasts: proAccess.hasPro
            )
        }
    }
}
