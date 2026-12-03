# Konto löschen und Belegdateien (Entwurf, 03.12.2026)

Dateien: `delete-account.sql` (Änderung), `check-delete-account.sql` (Prüfung,
12 Fälle, bricht absichtlich ab).

## Problem

`delete_account` entfernt Konto, Mitgliedschaften und die Bereiche, die der
Person allein gehören. Die Belegdateien liegen im Storage (`receipts`) und
gehören nicht zu dieser Transaktion. Zugriff darauf haben nur Mitglieder. Beide
Reihenfolgen waren schlecht:

- Erst Dateien, dann `delete_account`: scheitert das zweite, fehlen die
  Belege eines Kontos, das weiter besteht.
- Erst `delete_account`, dann Dateien: Die Mitgliedschaft ist weg, die
  Dateien lassen sich nicht mehr ansprechen und bleiben übrig.

## Was die Doku sagt (geprüft am 03.12.2026)

- Storage, "Delete Objects": "Deleting objects should always be done via the
  Storage API and NOT via a SQL query." Und: "Deleting objects via a SQL query
  will not remove the object from the bucket and will result in the object
  being orphaned."
  <https://supabase.com/docs/guides/storage/management/delete-objects>
- Storage, "Schema": "Deleting metadata doesn't remove the object from the
  underlying storage provider." Das Schema soll als schreibgeschützt gelten.
  <https://supabase.com/docs/guides/storage/schema/design>

Damit entfällt die Lösung, in `delete_account` die Zeilen aus `storage.objects`
zu löschen: Die Dateien blieben ohne Zeile zurück, unauffindbar und trotzdem
berechnet. (Nach meinem Kenntnisstand, nicht in der Doku belegt, sperrt Supabase das
Löschen aus `storage.objects` per SQL bei neueren Projekten sogar mit einem
Trigger.) Löschen geht nur über die API, und die gibt es
nur mit einem Zugangsschlüssel des Nutzers oder mit dem Dienstschlüssel. Der
Dienstschlüssel gehört nicht in die App.

## Entscheidung: Merkzettel statt Reihenfolge

Gewählt ist eine Mischung aus (b) und (c), ohne Dienstschlüssel und ohne
Aufräumjob:

1. `delete_account` trägt jeden Bereich, den es mit entfernt, in
   `private.pending_receipt_deletions` ein (Bereich, Nutzer, Zeit), in
   derselben Transaktion. Die Zeile hat keinen Verweis auf `auth.users` und
   überlebt das Konto.
2. Die Storage-Regeln für Lesen und Löschen (`select`, `delete` auf
   `storage.objects`) prüfen `private.may_handle_receipts(bereich)`: Mitglied
   **oder** Eintrag im Merkzettel für `auth.uid()`. Ablegen und Ersetzen
   bleiben Mitgliedern vorbehalten.
3. Die App ruft erst `delete_account` auf und löscht danach die Dateien der
   Bereiche, die sie vorher als "nur ich" erkannt hat. Der Zugangsschlüssel der
   Sitzung gilt nach dem Löschen noch bis zu seinem Ablauf (er ist nur signiert,
   der Server schlägt den Nutzer nicht nach), und der Merkzettel erlaubt genau
   diesen Zugriff.
4. Waren alle Ordner leer, ruft die App `finish_account_deletion()` auf, das
   den Merkzettel des Nutzers entfernt. Sonst bleibt er stehen.

Warum diese Reihenfolge (Konto zuerst):

- Der Punkt ohne Rückweg ist `delete_account`, und davor wird nichts
  Unumkehrbares getan. Scheitert der Aufruf, ist alles wie vorher, auch die
  Belege.
- Nach `delete_account` gibt es den Bereich nicht mehr. Kein Gerät und keine
  zweite Sitzung des Kontos kann danach noch eine Datei ablegen, die dann
  übrig bliebe. Vorher war das zwischen Löschen der Dateien und Löschen des
  Kontos möglich.
- Bricht die App nach dem Konto ab, steht der Rest im Merkzettel und lässt sich
  gezielt aufräumen (siehe unten).

Zugriffsrechte des Merkzettels: Er nennt nur Bereiche, die gerade samt Daten
entfernt wurden, und gilt nur für den Nutzer, der sie entfernt hat. Ein
Fremder bekommt dadurch nichts (Fall 1, 10, 11 der Prüfung). Die Tabelle hat
keine Rechte für `anon` und `authenticated`.

Bereich löschen (`delete_household`, `area-ownership.sql`) bleibt unverändert:
Dort wird mit `can_delete_household` geprüft, die Dateien gehen vorher, und
der Aufruf ist kurz. Das Restrisiko ist dasselbe (Dateien weg, Bereich bleibt),
betrifft aber nur den Bereich, den die Person gerade löschen will.

## Verworfen

- **(a) nur SQL:** Die Doku sagt, dass das die Dateien verwaist.
- **(b) mit Aufräumjob:** Bräuchte eine Edge Function mit Dienstschlüssel und
  einen Zeitplan, also mehr bewegliche Teile und einen Schlüssel auf dem
  Server. Der Merkzettel ist die Grundlage dafür, falls es später nötig wird.
- **(c) allein:** Prüft vorher nur, ob das Konto gelöscht werden *darf*. Es
  garantiert den Erfolg nicht, die Reihenfolge Dateien, dann Konto bliebe.

## Rest-Risiken

1. **Zugangsschlüssel nach dem Löschen:** Das Verfahren setzt voraus, dass
   Storage und PostgREST einen noch nicht abgelaufenen Schlüssel eines gelöschten
   Nutzers annehmen. Das ist so gebaut (der Schlüssel ist ein signiertes Token,
   die Sitzung wird beim Löschen entfernt, das Token nicht), aber **nicht mit
   dem echten Server geprüft**. Vor dem Release einmal mit einem Testkonto samt
   Beleg ausprobieren: Konto löschen, danach unter Storage > receipts
   nachsehen, ob der Ordner leer ist. Ist er es nicht, siehe 2.
2. **Reste:** Bricht die App nach `delete_account` ab (Netz weg, App beendet)
   oder läuft der Schlüssel ab, bleiben Dateien im Storage. Sie sind im
   SQL-Editor so auffindbar:
   `select household_id, user_id, created_at from private.pending_receipt_deletions;`
   Die Ordner `receipts/<household_id>` lassen sich dann im Dashboard unter
   Storage von Hand leeren. Danach die Zeilen löschen. Die Zeile bleibt auch
   dann stehen, wenn ein anderes Gerät oder eine ältere App die Dateien schon
   entfernt hat (zum Beispiel Android vor der Anpassung): Sie ist dann nur ein
   toter Eintrag.
3. **Datenschutz:** Bleibt ein Rest, enthält er Belege, die die Person löschen
   wollte. Daher gehört der Blick in den Merkzettel in die Routine nach
   Löschanfragen (Auftragsverarbeitung), bis Punkt 1 am echten Server bestätigt
   ist.
4. **Uhr:** Der Zugang gilt nur bis zum Ablauf des Schlüssels (standardmäßig
   eine Stunde). Die App erledigt das sofort; wer mit schlechtem Netz löscht,
   kann darüber hinausfallen.
5. **Nicht geprüft:** Das SQL wurde nicht gegen eine Datenbank ausgeführt (kein
   Zugriff). `check-delete-account.sql` muss einmal laufen. Das Löschrecht lässt
   sich dort nur über die Hilfsfunktion prüfen, weil Supabase das Löschen aus
   `storage.objects` per SQL sperrt.

## Reihenfolge der Einführung

1. `delete-account.sql` im Dashboard ausführen, dann `check-delete-account.sql`
   (erwartet zwölfmal `true`).
2. Danach die App mit der neuen Reihenfolge ausliefern.

- **App neu, SQL fehlt:** `delete_account` (alt) geht durch, das Entfernen der
  Dateien danach scheitert (keine Berechtigung), wird nur protokolliert. Die
  App ruft `finish_account_deletion` auf; fehlt die Funktion, wird auch das
  nur protokolliert. Das ist das Verhalten von heute.
- **SQL neu, App alt:** Die alte iOS-App löscht Dateien nach dem Konto und
  profitiert sofort. Die alte Android-App löscht sie davor, `delete_account`
  schreibt zusätzlich den Merkzettel; er bleibt als toter Eintrag stehen.
