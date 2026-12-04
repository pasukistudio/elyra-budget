# Bereich löschen und Belegdateien (ausgeführt am 04.12.2026)

Dateien: `delete-household.sql` (neue Funktionen), `check-delete-household.sql`
(Prüfung, 9 Fälle, bricht absichtlich ab). Am 04.12.2026 auf der Produktion
(Supabase-Projekt `elyra-budget`) ausgeführt, nachdem `delete-account.sql`
dort schon lief. Alle neun Fälle der Prüfung waren `true`, danach waren keine
Testdaten übrig. Beide neuen Funktionen (`delete_household_noted`,
`finish_household_deletion`) sind nur für `authenticated` ausführbar, nicht
für `anon`.

## Problem

Bisher entfernt die App beim Löschen eines Bereichs zuerst die Belegdateien
und ruft danach `delete_household` auf. Scheitert der zweite Schritt (Netz
weg, Zeitüberschreitung), bleibt der Bereich bestehen, aber ohne Belege, für
alle Mitglieder. Umgekehrt ging es nicht: Nach `delete_household` ist die
Mitgliedschaft weg und die Dateien lassen sich nicht mehr ansprechen.

## Lösung: wie beim Konto (siehe `delete-account.md`)

`delete_household_noted(household)` tut dasselbe wie `delete_household` und
trägt den Bereich zusätzlich in `private.pending_receipt_deletions` ein, für
den, der löscht. Die Speicherregeln aus `delete-account.sql` erlauben ihm
damit, die Dateien danach noch zu lesen und zu entfernen. Ist der Ordner leer,
ruft die App `finish_household_deletion(household)` auf, das nur diesen einen
Eintrag entfernt.

`delete_household` bleibt unverändert, damit ältere Apps (und Android) weiter
funktionieren.

## App (`AreaDeletionOrder`)

Die App nutzt die Funktion seit dem Einspielen, in dieser Reihenfolge:

- Server mit der neuen Funktion: Bereich zuerst, dann die Dateien, dann der
  Merkzettel. Scheitern die Dateien, ist der Bereich trotzdem weg; der
  Merkzettel bleibt und nennt den Rest.
- Server ohne die Funktion (Antwort `PGRST202`): wie bisher
  `can_delete_household`, Dateien, `delete_household`. Auf der Produktion
  greift dieser Rückfall jetzt nicht mehr; er bleibt für andere Server und
  für den Fall, dass die Funktion fehlt.
- Jede andere Fehlerantwort bricht ab, ohne etwas zu löschen.

## Reihenfolge der Einführung (so erfolgt am 04.12.2026)

1. `delete-account.sql` lief vorher (Tabelle und Speicherregeln).
2. `delete-household.sql` ausgeführt, dann `check-delete-household.sql`
   (neunmal `true`).
3. Die App braucht keine neue Version: Sie nutzt die Funktion, sobald es sie
   gibt.

## Rest-Risiken

- Zeitüberschreitung nach dem Löschen: Ein zweiter Versuch scheitert, weil der
  Bereich schon weg ist (nur der Besitzer darf löschen). Die Dateien bleiben
  dann liegen, der Merkzettel nennt sie. Aufräumen wie in
  `delete-account.md`, Punkt 2.
- Mit einem echten Konto in der App ist das Löschen eines geteilten Bereichs
  über die neue Reihenfolge noch nicht von Hand durchgespielt (Teil des
  Handtests der Kontoumstellung). Die Prüfung des SQL selbst ist erfolgt.
