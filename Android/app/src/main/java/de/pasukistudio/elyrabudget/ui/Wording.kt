package de.pasukistudio.elyrabudget.ui

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus
import java.time.YearMonth

/** Texte, die von Zahl oder Art abhängen; sie stehen hier, damit sie sich testen lassen. */

/** Begrüßung nach Tageszeit. Nachts ein „Hallo“, denn „Gute Nacht“ verabschiedet, wie in der iOS-App. */
internal fun greetingPeriod(hour: Int): String = when (hour) {
    in 5..10 -> Texts.s(R.string.editors_greeting_morning)
    in 11..13 -> Texts.s(R.string.editors_greeting_noon)
    in 14..17 -> Texts.s(R.string.editors_greeting_afternoon)
    in 18..22 -> Texts.s(R.string.editors_greeting_evening)
    else -> Texts.s(R.string.editors_greeting_night)
}

internal fun importSummary(count: Int): String = Texts.n(R.plurals.editors_import_summary, count)

/** „ihre“ für die freie Rücklage, „seine“ für das Sparziel. */
internal fun goalDeletionText(name: String, reserve: Boolean): String =
    Texts.s(if (reserve) R.string.editors_goal_deletion_reserve else R.string.editors_goal_deletion_goal, name)

internal fun firstContributionText(reserve: Boolean): String =
    Texts.s(if (reserve) R.string.editors_first_deposit_reserve else R.string.editors_first_deposit_goal)

/** Was beim Löschen einer Fixkosten-Buchung mit dem Termin passiert: Automatik bucht nicht neu, von Hand wird er wieder fällig. */
internal fun fixedCostBookingDeletionText(automatic: Boolean): String =
    Texts.s(if (automatic) R.string.editors_fixed_booking_automatic else R.string.editors_fixed_booking_manual)

/** Löschhinweis für eine Buchung; nennt, was mit ihr geht (iOS `DeletionMessage.transaction`). */
internal fun transactionDeletionText(title: String, hasReceipt: Boolean, hasLinkedContribution: Boolean): String {
    var text = Texts.s(R.string.editors_transaction_deletion, title)
    if (hasReceipt) text += " " + Texts.s(R.string.editors_transaction_deletion_receipt)
    if (hasLinkedContribution) text += " " + Texts.s(R.string.editors_transaction_deletion_deposit)
    return text
}

/**
 * Löschhinweis für ein Budget (iOS `DeletionMessage.budget` und `deleteUsedBudget`): Nur ein nie benutztes geht ganz,
 * ein benutztes bleibt in früheren Monaten.
 */
internal fun budgetDeletionText(name: String, used: Boolean, bookedThisMonth: Boolean): String = Texts.s(
    when {
        !used -> R.string.budgets_delete_unused
        bookedThisMonth -> R.string.budgets_delete_used_booked
        else -> R.string.budgets_delete_used
    },
    name,
)

internal fun budgetDeletionText(snapshot: Snapshot, budget: Budget): String =
    budgetDeletionText(budget.name, snapshot.isBudgetUsed(budget.id), snapshot.hasBookings(budget.id, YearMonth.now()))

/** Hinweis vor dem Archivieren (iOS `DeletionMessage.endBudget`): ab wann das Budget fehlt. */
internal fun budgetArchiveText(name: String, bookedThisMonth: Boolean): String =
    Texts.s(if (bookedThisMonth) R.string.budgets_end_booked else R.string.budgets_end, name)

internal fun budgetArchiveText(snapshot: Snapshot, budget: Budget): String =
    budgetArchiveText(budget.name, snapshot.hasBookings(budget.id, YearMonth.now()))

/** Was die Farbe eines Budgets in Worten sagt (iOS `budgetTitle`). */
internal fun budgetStateText(status: MonthlyBudgetStatus): String = Texts.s(
    when (status) {
        MonthlyBudgetStatus.NO_LIMIT -> R.string.budgets_no_limit
        MonthlyBudgetStatus.GREEN -> R.string.shell_status_green
        MonthlyBudgetStatus.ORANGE, MonthlyBudgetStatus.WARNING -> R.string.shell_status_warning
        MonthlyBudgetStatus.EXHAUSTED -> R.string.shell_status_exhausted
        MonthlyBudgetStatus.EXCEEDED -> R.string.shell_status_exceeded
    },
)

/** Wer einen Bereich sieht (iOS `AreaSharingSubtitle`); null, solange das Konto es nicht sagen kann. */
internal fun areaSharingText(status: AccountAreaStatus): String? = when (status) {
    is AccountAreaStatus.Owner -> if (status.others > 0) Texts.s(R.string.budgets_shared_with, status.others) else Texts.s(R.string.budgets_only_you)
    AccountAreaStatus.SignedOut, AccountAreaStatus.NotInAccount -> Texts.s(R.string.budgets_only_you)
    AccountAreaStatus.Member -> Texts.s(R.string.budgets_shared)
    AccountAreaStatus.Checking, AccountAreaStatus.Unknown -> null
}

/** Zeile unter einer aufgerundeten Buchung: „Original 12,30 € · 0,70 € gespart“. */
internal fun roundUpLine(original: java.math.BigDecimal, amount: java.math.BigDecimal, format: (java.math.BigDecimal) -> String): String =
    Texts.s(R.string.editors_round_up_line, format(original), format(amount - original))

/** Texte rund um den Beleg wie in der iOS-App (`TransactionEditorView`). */
internal object ReceiptTexts {
    val PRO_FEATURE: String get() = Texts.s(R.string.editors_receipt_pro_feature)
    val REMOVE: String get() = Texts.s(R.string.editors_receipt_remove)
    val REMOVE_TITLE: String get() = Texts.s(R.string.editors_receipt_remove_title)
    val REMOVE_MESSAGE: String get() = Texts.s(R.string.editors_receipt_remove_message)

    fun buttonTitle(hasReceipt: Boolean, pro: Boolean): String = when {
        hasReceipt -> REMOVE
        pro -> Texts.s(R.string.editors_receipt_add)
        else -> Texts.s(R.string.editors_receipt_add_pro)
    }
}

/** Texte der Statistik und des Teasers wie in der iOS-App (`ProAnalyticsView`). */
internal object StatisticsTexts {
    val TEASER_TITLE: String get() = Texts.s(R.string.editors_teaser_title)
    val TEASER_MESSAGE: String get() = Texts.s(R.string.editors_teaser_message)
    val TEASER_FEATURE: String get() = Texts.s(R.string.editors_teaser_feature)
    val FORECAST_FEATURE: String get() = Texts.s(R.string.editors_forecast_feature)
    val FOOTNOTE: String get() = Texts.s(R.string.editors_statistics_footnote)
    val ROUND_UP_FOOTNOTE: String get() = " " + Texts.s(R.string.editors_statistics_round_up_footnote)
    val ROUND_UP_TITLE: String get() = Texts.s(R.string.editors_rounded_up)
    fun roundUpSince(total: String) = Texts.s(R.string.editors_round_up_since, total)
    fun footnote(withRoundUp: Boolean) = FOOTNOTE + if (withRoundUp) ROUND_UP_FOOTNOTE else ""
    val REPORT_BUTTON: String get() = Texts.s(R.string.editors_report_button)
    val REPORT_ERROR_TITLE: String get() = Texts.s(R.string.editors_report_error_title)
    val REPORT_ERROR: String get() = Texts.s(R.string.editors_report_error)
}

/** Länge eines Balkens von 0 bis 1 im Verhältnis zum größten Betrag. */
internal fun barFraction(amount: Double, largest: Double): Float =
    if (largest <= 0.0) 0f else (amount / largest).coerceIn(0.0, 1.0).toFloat()
/** Löschhinweis für Fixkosten (iOS `DeletionMessage.fixedCost`). */
internal fun fixedCostDeletionText(title: String): String =
    Texts.s(R.string.editors_fixed_deletion, title)

/** Fälligkeit in der Zeile: Tag und Monat, das Jahr nur außerhalb des laufenden (iOS `dueDateText`). */
internal fun dueDateText(date: java.time.LocalDate, today: java.time.LocalDate = java.time.LocalDate.now()): String {
    return Texts.formatter(if (date.year == today.year) R.string.fmt_editors_due else R.string.fmt_editors_due_year).format(date)
}

/** Fälligkeit mit „· überfällig“, wenn der Termin vor heute lag. */
internal fun dueLine(date: java.time.LocalDate, today: java.time.LocalDate = java.time.LocalDate.now()): Pair<String, Boolean> {
    val overdue = date.isBefore(today)
    val text = dueDateText(date, today)
    return (if (overdue) Texts.s(R.string.editors_overdue_line, text) else text) to overdue
}

/** Dialoge zu Abmelden und Konto löschen im Wortlaut der iOS-App (`AccountView`). */
internal object AccountDialogs {
    val SIGN_OUT_TITLE: String get() = Texts.s(R.string.editors_sign_out_title)
    val SIGN_OUT_CONFIRM: String get() = Texts.s(R.string.editors_sign_out_confirm)
    val SIGN_OUT_MESSAGE: String get() = Texts.s(R.string.editors_sign_out_message)

    /** Wie iOS: die Einleitung für Abgemeldete. */
    val SIGNED_OUT_INTRO: String get() = Texts.s(R.string.editors_signed_out_intro)

    val DELETE_TITLE: String get() = Texts.s(R.string.editors_delete_account_title)
    val DELETE_CONFIRM: String get() = Texts.s(R.string.editors_delete_account_confirm)
    /** Wie iOS, ohne den Satz zu Apple (hier gibt es keine Anmeldung mit Apple). */
    val DELETE_MESSAGE: String get() = Texts.s(R.string.editors_delete_account_message)
    val DELETE_FOOTER: String get() = Texts.s(R.string.editors_delete_account_footer)
}

/**
 * Was das Aufrunden gesammelt hat: die Differenz zwischen gerundetem und
 * ursprünglichem Betrag der Buchungen, nicht der Stand der Rücklage (iOS
 * `RoundUpSavings`). Gezählt im gewählten Bereich, ohne Auswahl in allen.
 */
internal data class RoundUpSavings(val month: java.math.BigDecimal, val total: java.math.BigDecimal, val hasRoundedUp: Boolean) {
    companion object {
        fun of(transactions: List<de.pasukistudio.elyrabudget.data.Tx>, month: java.time.YearMonth, householdId: String?): RoundUpSavings {
            var inMonth = java.math.BigDecimal.ZERO
            var total = java.math.BigDecimal.ZERO
            var any = false
            for (tx in transactions) {
                if (householdId != null && tx.householdId != householdId) continue
                val original = tx.roundUpOriginal ?: continue
                val difference = tx.amount - original
                if (difference.signum() <= 0) continue
                any = true
                total += difference
                if (java.time.YearMonth.from(tx.date) == month) inMonth += difference
            }
            return RoundUpSavings(inMonth, total, any)
        }
    }
}

/** Beispieltexte der Einführung mit Beträgen in der gewählten Währung (iOS `onboardingAmount`). */
internal object OnboardingTexts {
    /** Das Gesamtbudget ist vorbelegt wie in iOS. */
    const val DEFAULT_MONTHLY = "1800"
    fun placeholder(currency: String?) = Texts.s(R.string.editors_onboarding_placeholder, de.pasukistudio.elyrabudget.data.Currencies.formatWhole(java.math.BigDecimal(1800), currency))
    fun example(amount: Int, description: String, currency: String?) =
        "${de.pasukistudio.elyrabudget.data.Currencies.formatWhole(java.math.BigDecimal(amount), currency)} $description"
}

/**
 * Aufforderung zum Monatsbudget (iOS `scheduleMonthlyBudgetPromptIfNeeded`): einmal je Bereich und
 * Monat, nur für einen nicht archivierten Bereich ohne Standardbudget und ohne Wert für den Monat.
 */
internal object MonthlyBudgetPrompt {
    fun key(householdId: String, month: java.time.YearMonth) = "$householdId.${month.year}-${month.monthValue}"

    fun isDue(
        household: de.pasukistudio.elyrabudget.data.Household, month: java.time.YearMonth,
        monthlyValue: java.math.BigDecimal?, alreadyShown: Boolean,
    ): Boolean =
        !household.isArchived && household.standardMonthlyBudget.signum() <= 0 && monthlyValue == null && !alreadyShown
}

/** Kleine Wortlaute, wie sie die iOS-App zeigt. */
internal object ScreenTexts {
    val ROUND_UP_FOOTNOTE: String get() = Texts.s(R.string.editors_round_up_footnote)
    fun budgetStatusFootnote(green: Int, orange: Int) = Texts.s(R.string.editors_budget_status_footnote, green, orange)
    val EXPORT_ERROR_TITLE: String get() = Texts.s(R.string.editors_export_error_title)
    val IMPORT_ERROR_TITLE: String get() = Texts.s(R.string.editors_import_error_title)
    fun versionLine(version: String, build: Long) = "$version (Build $build)"
    /** Titel des Sparziel-Editors: iOS nennt Neu und Bearbeiten gleich. */
    fun goalEditorTitle(reserve: Boolean) = Texts.s(if (reserve) R.string.editors_reserve else R.string.editors_savings_goal)
    /** Die Fußnote steht immer da, nicht erst bei fehlendem Betrag. */
    fun goalFootnote(reserve: Boolean) =
        Texts.s(if (reserve) R.string.editors_goal_footnote_reserve else R.string.editors_goal_footnote_goal)
}

/** Texte und Zahlen der Übersicht und des Budget-Details wie in iOS. */
internal object OverviewTexts {
    /** So viele letzte Buchungen zeigt die Übersicht (iOS `prefix(4)`). */
    const val RECENT_COUNT = 4
    val BUDGET_EXPENSES: String get() = Texts.s(R.string.editors_overview_expenses)
    val BUDGET_BOOKINGS: String get() = Texts.s(R.string.editors_overview_bookings)
    val BUDGET_NO_BOOKINGS: String get() = Texts.s(R.string.editors_overview_no_bookings)

    /** Ohne Monatslimit zeigt die Karte, was ausgegeben wurde, nicht einen negativen Rest. */
    fun headline(limit: java.math.BigDecimal, available: java.math.BigDecimal, used: java.math.BigDecimal): Pair<java.math.BigDecimal, String> =
        if (limit.signum() > 0) available to Texts.s(R.string.editors_overview_available) else used to Texts.s(R.string.editors_overview_spent)
}

/** Wenn die Anmeldung nicht auf dem Gerät gespeichert werden konnte. */
object SessionTexts {
    val SAVE_FAILED_TITLE: String get() = Texts.s(R.string.editors_session_failed_title)
    val SAVE_FAILED: String get() = Texts.s(R.string.editors_session_failed)
}
