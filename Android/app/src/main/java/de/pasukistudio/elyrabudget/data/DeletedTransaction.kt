package de.pasukistudio.elyrabudget.data

import java.time.LocalDate

/**
 * Alles, was das Löschen einer Buchung mitgenommen oder geändert hat, um es kurz danach zurückzuholen
 * (`Repository.restoreTransaction`), wie `DeletedTransaction` in iOS.
 */
class DeletedTransaction(
    val row: Row,
    /** Die mitgelöschten Einzahlungen. */
    val contributions: List<Row>,
    /** Der Termin der Fixkoste, den das Löschen übersprungen hat. */
    val skippedDay: LocalDate?,
    val reopenedPlan: ReopenedPlan?,
    /** Der Inhalt der Belegdatei, die mit der Buchung geht. */
    val receipt: ByteArray?,
) {
    /** Das Wirksamkeitsdatum einer Ratenzahlung, die durch das Löschen wieder offen ist. */
    data class ReopenedPlan(val previous: String?, val current: String?)

    val title: String get() = row.str("title").orEmpty()

    /**
     * Nicht bei Buchungen, die die App selbst anlegt: Ihre ID folgt aus dem Termin. Unter einer neuen
     * zurückgeholt, behielte ein Gerät, das den Termin inzwischen neu gebucht hat, beide.
     */
    val canBeUndone: Boolean
        get() = row.str("savings_goal_occurrence_date") == null &&
            (row.str("fixed_cost_occurrence_date") == null || row.bool("fixed_cost_booking_automatic") == false)
}
