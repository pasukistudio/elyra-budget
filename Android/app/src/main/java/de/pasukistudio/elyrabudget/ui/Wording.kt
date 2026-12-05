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
