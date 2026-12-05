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

/** Was beim Löschen einer Fixkosten-Buchung passiert: Automatik bucht nicht neu, von Hand wird sie wieder fällig. */
internal fun fixedCostBookingDeletionText(automatic: Boolean): String =
    if (automatic) "Diese Fixkosten-Buchung wird nicht erneut gebucht." else "Diese Buchung wird gelöscht; die Fixkosten werden wieder fällig."

/** Texte der Statistik und des Teasers wie in der iOS-App (`ProAnalyticsView`). */
internal object StatisticsTexts {
    const val TEASER_TITLE = "Dein Monat in Zahlen"
    const val TEASER_MESSAGE = "Wohin dein Geld geht, was übrig bleibt und wie sich Budgets entwickeln."
    const val TEASER_FEATURE = "Statistiken und Monatsberichte"
    const val FORECAST_FEATURE = "Detaillierte Sparprognosen"
    const val FOOTNOTE = "Ausgaben wie in der Übersicht: nach Abzug von Rückerstattungen und Anteilen aus Sparzielen, Fixkosten nur, wo das Budget sie anrechnet."
    const val REPORT_BUTTON = "Monatsbericht als PDF teilen"
    const val REPORT_ERROR_TITLE = "Bericht nicht möglich"
    const val REPORT_ERROR = "Der Bericht konnte nicht erstellt werden."
}

/** Länge eines Balkens von 0 bis 1 im Verhältnis zum größten Betrag. */
internal fun barFraction(amount: Double, largest: Double): Float =
    if (largest <= 0.0) 0f else (amount / largest).coerceIn(0.0, 1.0).toFloat()
