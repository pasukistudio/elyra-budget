# Eigener Abgleich zwischen SwiftData und Supabase (Entwurf)

Entscheidung vom 30.11.2026: Für die erste Zeit bauen wir den Abgleich selbst.
PowerSync bleibt eine spätere Möglichkeit, wenn die App stark wächst.

## Grundsätze

- SwiftData bleibt die lokale Datenbank. Die App funktioniert ohne Netz.
- Abgeglichen wird nur mit Konto. Ohne Konto bleibt alles wie heute.
- Datensätze behalten ihre UUID. Jeder Schritt darf wiederholt werden.
- Reihenfolge und Konflikte entscheidet der Server, nie die Handyuhr.

## Server (`sync.sql`)

- Jeder Haushalt hat einen **Änderungszähler**. Jede Änderung erhöht ihn und
  schreibt den Wert in `change_seq`. Weil die Zählerzeile bis zum Ende der
  Transaktion gesperrt ist, werden Werte in derselben Reihenfolge sichtbar,
  in der sie vergeben wurden.
- Löschen heißt `deleted_at` setzen. Geräte erfahren so davon. Gelöschtes
  bleibt gelöscht, auch wenn ein anderes Gerät den Eintrag noch bearbeitet.

## Hochladen

1. Lokale Änderungen seit dem letzten Mal aus dem SwiftData-Verlauf lesen.
2. Je Datensatz die ganze Zeile per `upsert` senden, Eltern vor Kindern:
   Haushalt, Budgets, Fixkosten, Sparziele, Buchungen, Beiträge.
   Der Haushalt selbst wird beim ersten Mal mit `insert` angelegt.
3. Erst nach Erfolg die Verlaufsmarke weiterschieben. Bricht es ab, wird
   derselbe Stand erneut gesendet.

## Herunterladen

1. Zählerstand `H` des Haushalts erfragen (`household_seq`).
2. Je Tabelle alle Zeilen mit `change_seq > letzterStand` und `<= H` holen.
3. In SwiftData übernehmen, als eigener Autor, damit die Übernahme nicht
   wieder hochgeladen wird. Dann `H` als letzten Stand merken.

Erst hochladen, dann herunterladen. Ausgelöst beim Öffnen, nach lokalen
Änderungen und beim Wechsel in den Hintergrund. Live-Benachrichtigungen können
später dazukommen.

## Konflikte

Pro Datensatz gewinnt die zuletzt eingetroffene ganze Zeile, außer er ist
gelöscht. Ändern zwei Personen offline verschiedene Felder derselben Buchung,
geht eine Änderung verloren. Für den Anfang nehmen wir das hin.
Ein- und Auszahlungen sind eigene Zeilen und überschreiben sich nicht.

## Mitgliedschaft

Die Liste der eigenen Haushalte wird bei jedem Abgleich geholt. Wird man
entfernt, endet der Abgleich; die lokale Kopie wird nicht still gelöscht.

## Zuerst zu klären (kleiner Versuch vor dem Bau)

- Liefert der SwiftData-Verlauf (`fetchHistory`) alle Schreibwege, auch
  Löschungen mit erhaltener `id` (`preserveValueOnDeletion`)?
- Verträgt sich das mit dem iCloud-gespiegelten Speicher, und lassen sich
  dessen Importe am Autor unterscheiden?

Klappt das nicht, führt die Repository-Schicht eine eigene Warteschlange.

## Tests, bevor es jemand benutzt

Zwei Geräte ändern dasselbe; Löschen gegen Ändern; Abbruch mitten im
Hochladen; wiederholtes Hochladen; neues Gerät mit leerem Stand; Entfernen aus
einem Haushalt.

## Nicht enthalten

Belege, Einstellungen und die Übertragung bestehender Daten (eigener Schritt).
