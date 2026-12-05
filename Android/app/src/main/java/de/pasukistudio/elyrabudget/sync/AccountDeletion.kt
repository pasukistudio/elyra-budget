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
 * Läuft die Anfrage nach dem Löschen in eine Zeitüberschreitung, sieht ein zweiter Versuch die
 * Bereiche nicht mehr (die Mitgliedschaften sind weg). Darum merkt sich [remember] die Bereiche
 * vor dem ersten Versuch, bis das Konto sicher weg ist; [remembered] liefert sie beim Wiederholen.
 *
 * Gibt zurück, ob alle Dateien entfernt und der Merkzettel abgeschlossen ist.
 */
suspend fun deleteAccountWithFiles(
    households: suspend () -> List<String>,
    remembered: () -> List<String> = { emptyList() },
    remember: (List<String>) -> Unit = {},
    deleteAccount: suspend () -> Unit,
    deleteFiles: suspend (String) -> Unit,
    finish: suspend () -> Unit,
    log: (String) -> Unit = {},
): Boolean {
    val own = remembered().toMutableList()
    for (household in households()) if (household !in own) own += household
    remember(own)
    deleteAccount()
    // Mit dem Konto ist die Liste erledigt; nur ein unklares Ende braucht sie.
    remember(emptyList())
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

/**
 * Was auf dem Gerät nach dem Löschen des Kontos geschieht (wie iOS): Die Daten
 * bleiben, nur der Abgleichstand des Kontos geht, die Anmeldung endet und das
 * Gerät gehört keinem Konto mehr. Die Sitzung ist mit dem Konto schon
 * erloschen; scheitert das lokale Abmelden, ist das kein Fehler.
 */
suspend fun leaveDeletedAccount(
    forgetSyncState: () -> Unit,
    signOut: suspend () -> Unit,
    forgetDataOwner: () -> Unit,
) {
    forgetSyncState()
    try {
        signOut()
    } catch (_: Exception) {
    }
    forgetDataOwner()
}
