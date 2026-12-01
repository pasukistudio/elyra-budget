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
- Ausnahme: Monatsbudgets und manuell gebuchte Fixkosten haben abgeleitete IDs.
  Legt jemand sie neu an, schickt die App ausdrücklich `deleted_at: null`
  (`revive-deleted.sql`, noch nicht ausgeführt).

- 30 Tage nach der Löschung leert der Server den Inhalt, die Markierung bleibt
  (`purge-deleted.sql`, noch nicht ausgeführt).

## Wie Änderungen erkannt werden

Das Gerät merkt sich je Datensatz einen Fingerabdruck des zuletzt abgeglichenen
Stands (`SyncState`, eine Datei pro Konto). Abweichend vom ersten Entwurf wird
dafür **nicht** der SwiftData-Verlauf genutzt: So bleiben die Datenmodelle und
das iCloud-Schema unverändert, und jeder Schreibweg wird erfasst. Der Preis:
Bei jedem Abgleich werden alle Daten gelesen.

- Fingerabdruck weicht ab oder fehlt: hochladen.
- Bekannt, aber lokal nicht mehr vorhanden: als gelöscht markieren.

## Hochladen

Je Datensatz die ganze Zeile per `upsert`, Eltern vor Kindern. Der Haushalt
selbst wird beim ersten Mal mit `insert` angelegt. Jeder fertige Schritt wird
gemerkt, ein Abbruch lässt sich wiederholen.

## Herunterladen

1. Zählerstand `H` des Haushalts erfragen (`household_seq`).
2. Je Tabelle alle Zeilen mit `change_seq > letzterStand` und `<= H` holen.
3. In SwiftData übernehmen, Fingerabdrücke und `H` merken.

Erst hochladen, dann herunterladen. Beim **ersten** Kontakt mit einem Haushalt
ist es umgekehrt, damit ein veralteter lokaler Stand den Server nicht
überschreibt.

## Schutzregeln

- Ganze Haushalte löscht der Abgleich nie.
- Sollen mehr als 20 und mehr als die Hälfte der Einträge gelöscht werden,
  hält er an.

## Konflikte

Pro Datensatz gewinnt die zuletzt eingetroffene ganze Zeile, außer er ist
gelöscht. Ändern zwei Personen offline verschiedene Felder derselben Buchung,
geht eine Änderung verloren. Für den Anfang nehmen wir das hin.
Ein- und Auszahlungen sind eigene Zeilen und überschreiben sich nicht.

## Mitgliedschaft

Die Liste der eigenen Haushalte wird bei jedem Abgleich geholt. Wird man
entfernt, endet der Abgleich; die lokale Kopie wird nicht still gelöscht.

Wer den Bereich verwaltet, kann ihn im Konto löschen (`area-ownership.sql`):
erst die Belege, dann der Haushalt mit allem darin. Das ist die einzige
Ausnahme von "ganze Haushalte werden nie gelöscht" neben dem Konto-Löschen und
geschieht nie durch den Abgleich selbst. Während des Löschens ruht der
Abgleich, und der Bereich ist als abgetrennt vermerkt, damit er nicht erneut
hochgeladen wird. Andere Geräte erfahren davon wie beim Entfernen und behalten
ihre Kopie. "Persönlich" lässt sich nicht löschen.

## Stand (30.11.2026)

Gebaut unter `ElyraBudget/Shared/Services/Backend/Sync`, nur im Debug-Build,
Start über *Konto-Werkzeuge ▸ Jetzt abgleichen*. Getestet mit zwei Geräten gegen
einen nachgebildeten Server (`ElyraBudgetTests+SyncEngine.swift`).

Erster Lauf gegen die echte Datenbank am 30.11.2026 vom iPhone: 38 Einträge
hochgeladen, der zweite Lauf übertrug nichts mehr. Ändern und Löschen sowie ein
zweites Gerät sind gegen die echte Datenbank noch nicht geprüft.

`ElyraBudgetTests+History.swift` hält den Versuch mit dem SwiftData-Verlauf
fest, falls wir ihn später doch brauchen.

Teilen: Einladungscode (12 Zeichen, nur der Hash liegt in der Datenbank) und
Beitreten unter *Konto* bzw. beim Budgetbereich. Automatischer Abgleich beim Öffnen und
Verlassen ist per Schalter wählbar. Mit einem zweiten Konto noch nicht
geprüft.

Solange die App offen ist und der Schalter an ist (`LiveSync`): Abgleich kurz
nach jedem lokalen Speichern, bei Meldungen von Supabase Realtime (dafür
`realtime.sql`) und als Rückfall alle 15 Sekunden.

## Tests, bevor es jemand benutzt

Zwei Geräte ändern dasselbe; Löschen gegen Ändern; Abbruch mitten im
Hochladen; wiederholtes Hochladen; neues Gerät mit leerem Stand; Entfernen aus
einem Haushalt.

## Einstellungen (01.12.2026)

Name (`profiles`), Darstellung und Farbe (`user_settings`) gehören zum Konto,
alles andere (Mitteilungen, App-Sperre, Ruhezeiten) bleibt auf dem Gerät. Das
Gerät merkt sich die zuletzt abgeglichenen Werte:

- Hier seitdem geändert: hochladen.
- Sonst gilt der Wert aus dem Konto, auch beim ersten Kontakt.
- Voreinstellungen werden nie als Erstes hochgeladen, damit sie die Wahl eines
  anderen Geräts nicht ersetzen. Ein Konto ohne Namen übernimmt den vom Gerät.

Eine eigene Farbe kommt auch auf einem Gerät ohne Pro an.

## Nicht enthalten

Die Übertragung bestehender Daten (eigener Schritt).

## Belege (01.12.2026)

Die Datei liegt im privaten Speicher-Bereich `receipts` unter
"haushalt/buchung/name", der Pfad in `transactions.receipt_path`. Der Name ist
bei jedem neuen Beleg neu, deshalb muss die App die Datei nie vergleichen.

- Erst die Datei hochladen, dann die Zeile.
- Eine Zeile nennt den Beleg nur, wenn es etwas zu sagen gibt. Ein Gerät ohne
  Beleg entfernt ihn nicht bei anderen.
- Grenzen: 2 MB je Datei, 1 GB je Haushalt. Was der Server nicht nimmt, bleibt
  auf dem Gerät, der Abgleich läuft weiter. Ein abgelehnter Beleg wird nicht von
  selbst erneut versucht.
- Ersetzte und gelöschte Belege werden entfernt. Beim Konto-Löschen entfernt die
  App vorher die Dateien der Bereiche, in denen niemand sonst ist.

`receipts.sql` (Speicher und Zugriffsregeln) ist seit dem 01.12.2026 angelegt;
`check-receipts.sql` prüft 4 Fälle, alle waren erfüllt.

Am 01.12.2026 mit einem echten Beleg geprüft: Eine Buchung mit Kamerafoto wurde
in einen neuen Bereich verschoben und kam samt Datei (225 KB, JPEG) im Konto an.
Eine zweite Person trat dem Bereich bei, und die Datei kam auf ihrem iPhone an.
Entfernen auf dem einen iPhone löschte die Datei und den Beleg auf dem anderen,
die Buchung blieb.

## iCloud-Spiegelung und eigener Abgleich nebeneinander (01.12.2026)

Nach der Umstellung läuft die SwiftData-Spiegelung weiter. Bei mehreren eigenen
Geräten kommt jede Änderung zweimal an. Nachgestellt im Test (ein zweiter
Datensatz mit derselben ID, **nicht** mit echtem CloudKit geprüft):

- Bis zur nächsten Bereinigung (App-Start oder Rückkehr in die App) liegt der
  Eintrag doppelt vor, und die beiden Kopien können verschiedene Werte zeigen.
- Die Bereinigung behält die Kopie mit dem neueren `updatedAt`. Die vom Abgleich
  angelegte Kopie hat keinen Beleg; im Test ging der Beleg dadurch verloren.
- Löschen heilte sich beim zweiten Abgleich selbst, eine Änderung ging in
  20 Durchläufen nicht verloren.

Entschieden und gebaut am 01.12.2026 (Debug-Build): Nach der Umstellung öffnet
die App denselben Speicher beim nächsten Start ohne CloudKit. Die Daten in
iCloud bleiben unangetastet. Bis zum Neustart gleicht das Konto nicht von selbst
ab, und die App bittet darum, sie neu zu öffnen. iCloud-Teilen wird nicht mehr
angeboten. Die Bereinigung übernimmt einen Beleg, den nur die verworfene Kopie
hat. Wer umgestellt hat, kehrt nicht zu iCloud zurück, auch nicht nach Abmelden
oder Konto löschen (Vorgabe vom 01.12.2026). Die Daten liegen dann nur auf dem
Gerät.

Damit das auch nach einer Neuinstallation gilt, legt die App zusätzlich einen
Vermerk im Schlüsselbund ab (bleibt beim Löschen der App; über den
iCloud-Schlüsselbund auch auf neuen Geräten). Er zählt nur, wenn noch kein
lokaler Speicher da ist: Ein anderes eigenes Gerät mit Daten gleicht weiter über
iCloud ab, bis es selbst umstellt. Auf einem leeren Gerät mit Vermerk zeigt die
App "Willkommen zurück": anmelden und die Daten aus dem Konto holen, oder leer
anfangen. Ohne iCloud-Schlüsselbund und ohne Wiederherstellung aus einem Backup
weiß ein neues iPhone nichts davon.

Geprüft: Ein Speicher behielt im Simulator Buchungen, Belege und Verknüpfungen
beim Wechsel mit, ohne und wieder mit CloudKit und blieb beschreibbar.

Auf einem echten iPhone geprüft (01.12.2026, Test-App): Alle 47 vorhandenen
Buchungen blieben, eine danach angelegte Buchung bekam keine CloudKit-Metadaten,
wird also nicht gespiegelt.
