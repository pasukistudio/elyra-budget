# Free und Pro

Ziel: Pro bietet einen spürbaren Mehrwert und wird angeboten, wenn er gerade
nützt. Kein Zwang, keine Mengenbegrenzungen im Alltag.

## Heutiger Stand im Code

Pro: Statistiken und Monatsberichte, Sparprognosen im Detail, CSV- und
PDF-Export, CSV-Import, Belege, wiederkehrende Buchungen erkennen, Bereiche
teilen, eigene Farben. Alles andere ist frei und unbegrenzt.

## Entschieden (30.11.2026)

- **CSV-Import bleibt Pro.**
- **Teilen:** Nur eine Person zahlt, die eingeladene nichts.
- **Das Abo bekommt eine kostenlose Testphase** von 14 Tagen.
- **Der Abgleich der eigenen Geräte bleibt frei.**
- **Pro endet beim Teilen:** 7 Tage Kulanz, danach pausiert das Teilen. Alle
  behalten ihre Daten, nichts wird gelöscht; mit Pro läuft der Abgleich weiter
  und führt zusammen.
- **Jedes Mitglied darf zahlen** und hält damit das Teilen aufrecht.
- **Lifetime bleibt, aber teurer** (Richtwert: etwa drei Jahre Abo). Wer ihn
  schon hat, behält alles. Preis in App Store Connect einstellen; vorher die
  Serverkosten nachrechnen.
- Dafür muss der Server den Pro-Status kennen (Prüfung der Käufe bei Apple,
  später Google).

**Frei:** Buchungen, Budgets, Bereiche, Fixkosten, Sparziele (unbegrenzt),
Mitteilungen, Datensicherung, Einladung annehmen.

**Pro:** Bereiche teilen, Statistiken und Monatsberichte, Prognosen, CSV-Import,
Export, Belege, Erkennen wiederkehrender Buchungen, eigene Farben.

## Belege und Speicher (01.12.2026)

Belege bleiben Pro und liegen bei Supabase, mit Grenzen: Fotos werden auf
1600 Pixel und JPEG 0,5 verkleinert, PDFs höchstens 2 MB, 1 GB je Haushalt
(vom Server durchgesetzt). Grobe Rechnung: Auch 100 Belege im Monat kosten nach
fünf Jahren nur wenige Cent im Monat; ins Gewicht fällt die feste Gebühr des
Pro-Tarifs (25 $ im Monat). Läuft Pro aus, bleiben vorhandene Belege erhalten.

## Noch offen
- Der Server prüft vor einem Beleg-Upload nicht, ob Pro vorliegt.

- Heute prüft nur die App, ob Pro vorliegt, nicht der Server.

## Stand der Umsetzung (30.11.2026)

Gebaut: Vergleich Frei/Pro auf der Kaufseite, Anzeige der Testphase, Vorschau statt Sperre bei Statistik und
Prognose, Hinweis in der ersten Monatswoche, Prognose-Mitteilungen nur mit Pro,
Einladen nur mit Pro. Die Regel "7 Tage Kulanz, dann Pause" ist als
`SharingAccess` samt Test vorhanden, aber **noch nicht wirksam**: Dafür muss der
Server die Käufe prüfen.

Free-Ansicht im Debug-Build: Einstellungen > Entwicklung > "Free-Ansicht
testen".

## Preise in App Store Connect (Stand 30.11.2026, Deutschland)

Monatlich 2,99 € und jährlich 24,99 € (unverändert), Lifetime 74,99 € (vorher
59,99 €). Beide Abos haben 2 Wochen kostenlos als Einführungsangebot, ohne
Enddatum. App, Abos und Lifetime gibt es vorerst
bewusst nur in Deutschland; weitere Märkte folgen später.

## Zum Kaufen einladen statt drängen

- Statt Sperrschild eine echte Vorschau mit den eigenen Daten zeigen, etwa den
  letzten Monat der Statistik, Rest unscharf.
- Anbieten im passenden Moment: Monatswechsel, Sparziel angelegt, jemanden
  einladen wollen.
- Kostenlose Testphase beim Abo (in App Store Connect einrichten).
- Kein Aufpoppen beim Start; "Später" bleibt ohne Nachteil.
- Vergleichstabelle Free/Pro auf der Kaufseite.
- Wer schon gekauft hat, behält alles.
