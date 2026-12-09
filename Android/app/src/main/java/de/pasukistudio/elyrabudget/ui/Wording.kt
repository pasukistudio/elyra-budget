package de.pasukistudio.elyrabudget.ui

/** Texte, die von Zahl oder Art abhängen; sie stehen hier, damit sie sich testen lassen. */

/** Begrüßung nach Tageszeit. Nachts ein „Hallo“, denn „Gute Nacht“ verabschiedet, wie in der iOS-App. */
internal fun greetingPeriod(hour: Int): String = when (hour) {
    in 5..10 -> "Guten Morgen"
    in 11..13 -> "Guten Mittag"
    in 14..17 -> "Guten Nachmittag"
    in 18..22 -> "Guten Abend"
    else -> "Hallo"
}

internal fun importSummary(count: Int): String =
    (if (count == 1) "1 Buchung wird importiert" else "$count Buchungen werden importiert") + ". Bestehende Buchungen bleiben unverändert."

/** „ihre“ für die freie Rücklage, „seine“ für das Sparziel. */
internal fun goalDeletionText(name: String, reserve: Boolean): String =
    "„$name“ und ${if (reserve) "ihre" else "seine"} Einzahlungen werden dauerhaft gelöscht."

internal fun firstContributionText(reserve: Boolean): String =
    "Füge die erste Einzahlung für ${if (reserve) "diese Rücklage" else "dieses Sparziel"} hinzu."

/** Was beim Löschen einer Fixkosten-Buchung mit dem Termin passiert: Automatik bucht nicht neu, von Hand wird er wieder fällig. */
internal fun fixedCostBookingDeletionText(automatic: Boolean): String =
    if (automatic) "Der Termin wird nicht erneut gebucht." else "Die Fixkosten werden wieder fällig."

/** Löschhinweis für eine Buchung; nennt, was mit ihr geht (iOS `DeletionMessage.transaction`). */
internal fun transactionDeletionText(title: String, hasReceipt: Boolean, hasLinkedContribution: Boolean): String {
    var text = "Die Buchung „$title“ wird dauerhaft gelöscht."
    if (hasReceipt) text += " Der Beleg wird ebenfalls gelöscht."
    if (hasLinkedContribution) text += " Die zugehörige Einzahlung in ein Sparziel wird entfernt."
    return text
}

/** Löschhinweis für ein Budget (iOS `DeletionMessage.budget`). */
internal fun budgetDeletionText(name: String): String =
    "Das Budget „$name“ wird dauerhaft gelöscht. Die Buchungen bleiben erhalten, ohne Budget."

/** Zeile unter einer aufgerundeten Buchung: „Original 12,30 € · 0,70 € gespart“. */
internal fun roundUpLine(original: java.math.BigDecimal, amount: java.math.BigDecimal, format: (java.math.BigDecimal) -> String): String =
    "Original ${format(original)} · ${format(amount - original)} gespart"

/** Texte rund um den Beleg wie in der iOS-App (`TransactionEditorView`). */
internal object ReceiptTexts {
    const val PRO_FEATURE = "Belege an Buchungen"
    const val REMOVE = "Beleg entfernen"
    const val REMOVE_TITLE = "Beleg entfernen?"
    const val REMOVE_MESSAGE = "Der Beleg wird beim Speichern von der Buchung gelöst."

    fun buttonTitle(hasReceipt: Boolean, pro: Boolean): String = when {
        hasReceipt -> REMOVE
        pro -> "Foto oder PDF hinzufügen"
        else -> "Foto oder PDF hinzufügen · PRO"
    }
}

/** Texte der Statistik und des Teasers wie in der iOS-App (`ProAnalyticsView`). */
internal object StatisticsTexts {
    const val TEASER_TITLE = "Dein Monat in Zahlen"
    const val TEASER_MESSAGE = "Wohin dein Geld geht, was übrig bleibt und wie sich Budgets entwickeln."
    const val TEASER_FEATURE = "Statistiken und Monatsberichte"
    const val FORECAST_FEATURE = "Detaillierte Sparprognosen"
    const val FOOTNOTE = "Ausgaben wie in der Übersicht: nach Abzug von Rückerstattungen und Anteilen aus Sparzielen, Fixkosten nur, wo das Budget sie anrechnet."
    const val ROUND_UP_FOOTNOTE = " Aufgerundet: Summe der Rundungsdifferenzen deiner Buchungen, nicht der Stand der Rücklage."
    const val ROUND_UP_TITLE = "Aufgerundet"
    fun roundUpSince(total: String) = "Seit Beginn: $total"
    fun footnote(withRoundUp: Boolean) = FOOTNOTE + if (withRoundUp) ROUND_UP_FOOTNOTE else ""
    const val REPORT_BUTTON = "Monatsbericht als PDF teilen"
    const val REPORT_ERROR_TITLE = "Bericht nicht möglich"
    const val REPORT_ERROR = "Der Bericht konnte nicht erstellt werden."
}

/** Länge eines Balkens von 0 bis 1 im Verhältnis zum größten Betrag. */
internal fun barFraction(amount: Double, largest: Double): Float =
    if (largest <= 0.0) 0f else (amount / largest).coerceIn(0.0, 1.0).toFloat()
/** Löschhinweis für Fixkosten (iOS `DeletionMessage.fixedCost`). */
internal fun fixedCostDeletionText(title: String): String =
    "„$title“ wird dauerhaft gelöscht. Bereits gebuchte Termine bleiben in den Buchungen."

/** Fälligkeit in der Zeile: Tag und Monat, das Jahr nur außerhalb des laufenden (iOS `dueDateText`). */
internal fun dueDateText(date: java.time.LocalDate, today: java.time.LocalDate = java.time.LocalDate.now()): String {
    val pattern = if (date.year == today.year) "d. MMM" else "d. MMM yyyy"
    return java.time.format.DateTimeFormatter.ofPattern(pattern, java.util.Locale.GERMANY).format(date)
}

/** Fälligkeit mit „· überfällig“, wenn der Termin vor heute lag. */
internal fun dueLine(date: java.time.LocalDate, today: java.time.LocalDate = java.time.LocalDate.now()): Pair<String, Boolean> {
    val overdue = date.isBefore(today)
    val text = dueDateText(date, today)
    return (if (overdue) "$text · überfällig" else text) to overdue
}

/** Dialoge zu Abmelden und Konto löschen im Wortlaut der iOS-App (`AccountView`). */
internal object AccountDialogs {
    private fun t(id: Int) = de.pasukistudio.elyrabudget.Texts.s(id)

    val SIGN_OUT_TITLE: String get() = t(de.pasukistudio.elyrabudget.R.string.account_sign_out_title)
    val SIGN_OUT_CONFIRM: String get() = t(de.pasukistudio.elyrabudget.R.string.account_sign_out)
    val SIGN_OUT_MESSAGE: String get() = t(de.pasukistudio.elyrabudget.R.string.account_sign_out_message)

    /** Wie iOS: die Einleitung für Abgemeldete. */
    val SIGNED_OUT_INTRO: String get() = t(de.pasukistudio.elyrabudget.R.string.account_signed_out_intro)

    val DELETE_TITLE: String get() = t(de.pasukistudio.elyrabudget.R.string.account_delete_title)
    val DELETE_CONFIRM: String get() = t(de.pasukistudio.elyrabudget.R.string.account_delete_account)
    /** Wie iOS, ohne den Satz zu Apple (hier gibt es keine Anmeldung mit Apple). */
    val DELETE_MESSAGE: String get() = t(de.pasukistudio.elyrabudget.R.string.account_delete_message)
    val DELETE_FOOTER: String get() = t(de.pasukistudio.elyrabudget.R.string.account_delete_footer)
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
    fun placeholder(currency: String?) = "Zum Beispiel ${de.pasukistudio.elyrabudget.data.Currencies.formatWhole(java.math.BigDecimal(1800), currency)}"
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
    const val ROUND_UP_FOOTNOTE = "Neue Ausgaben werden auf ganze Beträge aufgerundet, zum Beispiel 4,30 auf 5,00. Die Differenz wird automatisch als freie Rücklage gespeichert. Gilt für Ausgaben, die du selbst einträgst. Fixkosten, Sparen und Import bleiben unverändert, ebenso bestehende Buchungen, auch beim Ausschalten."
    fun budgetStatusFootnote(green: Int, orange: Int) =
        "Die Budgetkarte ist bis $green % des Budgets grün, bis $orange % orange und darüber rot."
    const val EXPORT_ERROR_TITLE = "Export nicht möglich"
    const val IMPORT_ERROR_TITLE = "CSV-Import nicht möglich"
    fun versionLine(version: String, build: Long) = "$version (Build $build)"
    /** Titel des Sparziel-Editors: iOS nennt Neu und Bearbeiten gleich. */
    fun goalEditorTitle(reserve: Boolean) = if (reserve) "Rücklage" else "Sparziel"
    /** Die Fußnote steht immer da, nicht erst bei fehlendem Betrag. */
    fun goalFootnote(reserve: Boolean) =
        if (reserve) "Eine freie Rücklage hat keinen festen Zielbetrag." else "Ein Sparziel benötigt einen Zielbetrag."
}

/** Texte und Zahlen der Übersicht und des Budget-Details wie in iOS. */
internal object OverviewTexts {
    /** So viele letzte Buchungen zeigt die Übersicht (iOS `prefix(4)`). */
    const val RECENT_COUNT = 4
    const val BUDGET_EXPENSES = "Ausgaben"
    const val BUDGET_BOOKINGS = "Buchungen"
    const val BUDGET_NO_BOOKINGS = "Keine Buchungen in diesem Monat"

    /** Ohne Monatslimit zeigt die Karte, was ausgegeben wurde, nicht einen negativen Rest. */
    fun headline(limit: java.math.BigDecimal, available: java.math.BigDecimal, used: java.math.BigDecimal): Pair<java.math.BigDecimal, String> =
        if (limit.signum() > 0) available to "verfügbar in diesem Monat" else used to "ausgegeben in diesem Monat"
}

/** Wenn die Anmeldung nicht auf dem Gerät gespeichert werden konnte. */
object SessionTexts {
    const val SAVE_FAILED_TITLE = "Anmeldung nicht gespeichert"
    const val SAVE_FAILED = "Du bist angemeldet, aber das Gerät konnte die Anmeldung nicht speichern. Nach einem Neustart der App musst du dich vielleicht erneut anmelden. Prüfe, ob noch Speicherplatz frei ist."
}
