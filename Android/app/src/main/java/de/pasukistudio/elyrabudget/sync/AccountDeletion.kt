package de.pasukistudio.elyrabudget.sync

/**
 * Die Reihenfolge beim Löschen des Kontos. Dateien lassen sich nur über die
 * Storage-API entfernen, und das setzt Zugriff auf den Ordner voraus. Das Konto
 * ist der eine Schritt ohne Rückweg, deshalb geht davor nichts weg: Scheitert
 * es, ist alles wie vorher. Danach erlaubt die Datenbank der Person noch, die
 * Dateien der Bereiche zu entfernen, die mit dem Konto gegangen sind (siehe
 * `supabase/design/delete-account.md`). Ein Fehler dort ist nur ein Protokoll-
 * eintrag: Das Konto ist ohnehin weg, und der Server behält einen Merkzettel.
 *
 * Gibt zurück, ob alle Dateien entfernt und der Merkzettel abgeschlossen ist.
 */
suspend fun deleteAccountWithFiles(
    households: suspend () -> List<String>,
    deleteAccount: suspend () -> Unit,
    deleteFiles: suspend (String) -> Unit,
    finish: suspend () -> Unit,
    log: (String) -> Unit = {},
): Boolean {
    val own = households()
    deleteAccount()
    var complete = true
    for (household in own) {
        try {
            deleteFiles(household)
        } catch (error: Exception) {
            complete = false
            log("Belege konnten nicht entfernt werden: ${error.message}")
        }
    }
    // Ohne Abschluss behält der Server seinen Merkzettel; so ist es gewollt, wenn etwas bleibt.
    if (!complete) return false
    return try {
        finish()
        true
    } catch (error: Exception) {
        log("Merkzettel für Belege nicht abgeschlossen: ${error.message}")
        false
    }
}
