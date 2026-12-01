# Die Umstellung aus Sicht der Nutzer (Entwurf)

Vorgabe: Nutzer machen kein Backup und lesen keine Anleitungen. Die App muss
sie an die Hand nehmen. Allen muss klar sein, dass der Abgleich bald nur noch
über Supabase läuft.

## Drei Versionen

| Version | Inhalt | Nutzer müssen |
|---|---|---|
| A: Ankündigung | Hinweis in der App, was sich ändert und ab wann | nichts |
| B: Übergang | iCloud läuft weiter, Umstellung mit Assistent | umstellen, wann sie wollen |
| C: Abschluss | iCloud-Abgleich entfernt | nichts; wer nicht umgestellt hat, behält die Daten auf dem Gerät und kann später umstellen |

Version A kann früh erscheinen, auch bevor der Assistent fertig ist.

**Übergang: eine Woche** ab Version B (entschieden am 30.11.2026, wenige
Nutzer: höchstens 11, davon drei bekannt).

Weil die Woche kurz ist und Geräte Versionen überspringen:

- Version C enthält Hinweis und Assistent weiterhin. Wer direkt von der alten
  Version auf C springt, wird genauso geführt.
- Version C löscht keine lokalen Daten; umstellen geht auch Wochen später.
- Mehrere Geräte oder gemeinsamer Haushalt: Bis alle umgestellt haben, kommen
  Änderungen nicht an. Das sagt die App deutlich.

## Hinweis in der App

- Beim ersten Start nach dem Update: eine Seite mit dem Warum, dem Zeitplan und
  zwei Knöpfen, "Jetzt umstellen" (ab Version B) und "Später".
- Danach ein dauerhafter, kleiner Hinweis in Übersicht und Einstellungen, bis
  umgestellt ist. Kurz vor Ende des Übergangs erneut als Seite.
- Dieselbe Information in den App-Store-Versionshinweisen.

## Assistent (Version B)

1. Was passiert: Daten werden **kopiert**, doppelt Gebuchtes wird bereinigt.
   Wo sie liegen (EU), Link zur Datenschutzerklärung.
2. Gerät allein oder mehrere Geräte oder gemeinsamer Haushalt? Davon hängen die
   nächsten Texte ab.
3. Anmelden (Apple oder E-Mail).
4. Die App sichert selbst, ohne Zutun. Die Sicherung bleibt auffindbar.
5. Prüfen und übertragen, mit Fortschritt. Abbruch ist ungefährlich.
6. Nachzählen: "142 Buchungen, 6 Budgets, 3 Sparziele übertragen" - oder
   verständlich sagen, was nicht ging; dann bleibt alles beim Alten.
7. Fertig, und was als Nächstes zu tun ist (zweites Gerät, Einladung).

## Gemeinsamer Haushalt

- Wer den Haushalt angelegt hat, stellt zuerst um und bekommt den
  Einladungscode mit einem fertigen Text zum Weiterschicken.
- Die andere Person wählt im Assistenten "Ich wurde eingeladen" und legt den
  Haushalt nicht selbst an.
- Klar sagen: Solange nur eine Person umgestellt hat, seht ihr die Änderungen
  der anderen nicht.

## Einträge, die nur auf einem Gerät liegen

- Dieselbe Fixkosten- oder Sparbuchung zum selben Fälligkeitstag unter anderer
  ID ist eine Dublette: Es gilt der Eintrag aus dem Konto, die Kopie auf dem
  Gerät wird entfernt. Nichts wird als übersprungen vermerkt.
- Alles andere wird mit Datum und Betrag aufgelistet. Im gemeinsamen Haushalt:
  "Auch übertragen" oder "Vom Gerät entfernen", damit beide dasselbe sehen. Bei
  eigenen Geräten: "Auch übertragen" oder "Nur auf diesem Gerät lassen".
- Entfernt wird erst nach erfolgreichem Nachzählen. Die Sicherung behält alles.

## Teilen nach der Umstellung

In der Bereichsverwaltung: "Bereich teilen" erstellt einen Einladungscode mit
fertigem Text zum Verschicken (braucht Pro), "Bereich beitreten" nimmt einen
Code an (frei).

"Teilen & Mitglieder" zeigt, wer dabei ist (mit dem Namen aus den
Einstellungen). Wer den Bereich verwaltet (zuerst, wer ihn angelegt hat), kann
andere entfernen oder die Verwaltung an sie übergeben; alle anderen können ihn
verlassen. Beim Verlassen verschwindet der Bereich vom eigenen Gerät, im Konto
bleibt alles.

Am Ende der Bereichsseite heißt der Knopf je nach Lage "Bereich überall
löschen" (verwaltet), "Bereich löschen" (nicht im Konto) oder "Von diesem Gerät
löschen" (abgemeldet oder ohne Netz). Mitglieder bekommen keinen Löschknopf,
sondern den Hinweis auf "Verlassen".

## Abgemeldet nach der Umstellung

In der Übersicht steht "Abgemeldet – nichts wird abgeglichen" mit dem Weg zur
Anmeldung, in den Einstellungen dasselbe bei "Konto". Wer das Konto gelöscht
hat, liest dort, dass nichts abgeglichen wird, und kann neu umstellen. Eine
gespeicherte Anmeldung zählt auch ohne Netz.

## Neuinstallation und neues iPhone

Wer schon umgestellt hat, sieht auf einem leeren Gerät "Willkommen zurück",
meldet sich an und bekommt die Daten aus dem Konto (gebaut am 01.12.2026,
Debug-Build, siehe `sync.md`).

## Zweites Gerät derselben Person

Dort nur anmelden. Der Assistent erkennt, dass das Konto schon Daten hat.

## Offen

- Bleibt die App ohne Konto nutzbar (ohne Abgleich)? Vorschlag: ja.
- Prüfen, dass der lokale Bestand erhalten bleibt, wenn iCloud in Version C
  abgeschaltet wird.

## Stand der Umsetzung (30.11.2026)

Gebaut, bisher nur im Debug-Build: Seite beim Start und erneut zwei Tage vor
Ende, Hinweis in Übersicht und Einstellungen, Assistent mit Sicherung (Ordner
`Sicherungen` in den App-Dokumenten, zusätzlich zum Teilen angeboten),
Vorabprüfung, Beitritt, Rückfrage zu Einträgen, die nur auf diesem Gerät liegen,
Übertragen und Nachzählen. Nach der Umstellung ruht der alte Abgleich geteilter
Bereiche. Das bleibt auch nach Abmelden oder Konto löschen so; nur Konto löschen
bietet den Assistenten wieder an.

Zum Testen: Einstellungen > Entwicklung > "Umstellung testen" (A, B, C). Das
Enddatum wird erst zur Veröffentlichung von Version B gesetzt
(`SwitchStage.releaseDeadline`).

Am 30.11.2026 mit echten Daten auf zwei iPhones durchgespielt (Test-App):
Anmelden, Übertragen und Beitreten haben funktioniert. Dabei fielen doppelte
Mietbuchungen auf, weil der alte Abgleich wegen vollem iCloud-Speicher stehen
geblieben war. Die danach gebaute Bereinigung wurde am selben Abend mit einem
erneuten Beitritt auf einem iPhone geprüft und hat funktioniert.

Noch offen:

- Datenschutzerklärung um Supabase ergänzen, bevor der Link genügt.
- Die iCloud-Spiegelung endet nach der Umstellung mit dem nächsten Start der
  App (siehe `sync.md`). Auf einem echten iPhone geprüft am 01.12.2026.
