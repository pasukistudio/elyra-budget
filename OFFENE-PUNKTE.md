# Offene Punkte

Stand: 05.12.2026 (aufgeräumt gegen Code, Git und Docs von `main`)

Kurz: Version 1.6.0 (Build 1.6.1) mit Konto ist seit 03.12.2026 im App Store.
Im Projekt ist `ACCOUNT` für Debug, TestFlight und Release gesetzt; das
TestFlight-Schema setzt zusätzlich `INTERNAL_PRO`. Das Enddatum der
Übergangszeit für Bestandskunden ist `SwitchStage.releaseDeadline` =
**31.12.2026**. Entwicklerwerkzeuge (Umstellungsstufe wählen, Konto-Werkzeuge,
Pro testen, Beispieldaten) bleiben nur im Debug-Build. Aktuelle Version in
`main`: 1.6.2 (Android versionCode 2).

Kennzeichnung: `[ ]` offen, `[x]` erledigt (nachgewiesen), **zu prüfen** =
Stand unklar, nicht geraten.

## Pflicht vor 1.6.2

- [ ] **Handtest 1.6.2** mit zwei frischen Testkonten durchspielen:
      `Handtest-Kontoumstellung-1.6.2.md` (Umstellung, Kontowechsel mit
      "Daten übernehmen", Abgleich offline/online, Teilen und Einladen) plus
      `supabase/design/pruefliste-zwei-geraete.md` und `Android/SYNC-TEST.md`.
      Nie mit dem echten Konto. Darin stecken auch diese bisher offenen Punkte:
      Kontoseite angemeldet auf echtem Gerät, Umstellung auf echtem Gerät mit
      echter Anmeldung, Name/Darstellung/Farbe auf zwei Geräten, Entfernen
      eines Mitglieds durch den Eigentümer, geteilten Bereich mit echtem Konto
      löschen.
- [ ] Texte für 1.6.2 durch Pascal lesen: `AppStore/neues-1.6.2.txt` und
      `AppStore/play-neues-1.6.2.txt`; `WhatsNew` in der App auf 1.6.2
      anpassen (zu prüfen, ob schon geschehen).
- [ ] Nach dem Release beobachten: neue Konten, Fehler und das Mail-Limit
      (30 pro Stunde) in Supabase; Free-Tarif bis zu den ersten Abos.
- [ ] Datenschutz: Entwurf `AppStore/konto-datenschutz-entwurf.md` und die
      Datenschutzerklärung auf der Website von Pascal rechtlich lesen lassen
      (nicht rechtlich geprüft). Dazu **zu prüfen**: Steht dort, dass Namen der
      Mitglieder in `profiles` liegen? Stimmt `PrivacyInfo.xcprivacy`
      (E-Mail, Name, Nutzer-ID, sonstige Finanzdaten, Fotos, sonstige Inhalte,
      verknüpft, App-Funktion, kein Tracking) mit App Store Connect überein?
- [ ] Mit einem echten Konto einen **geteilten Bereich löschen** (Handtest):
      Funktion `delete-household` ist auf der Produktion, die App nutzt sie in
      der richtigen Reihenfolge (`AreaDeletionOrder`).
- [ ] Lesbarkeit der stärker verkleinerten Belegfotos an einem echten Beleg
      prüfen.

## Danach (nach 1.6.2, vor oder um den 31.12.2026)

- [ ] **Android veröffentlichen** (Anleitung `Android/README.md`, Vorlage
      `AppStore/play-store-vorlage.md`): Play-Konto, Play App Signing und
      Signierschlüssel, Produkte (Abos `…pro.monthly`, `…pro.yearly` mit 14
      Tagen Testphase, Lifetime) samt Lizenztestern über einen Test-Track,
      Altersfreigabe, Datenschutz- und Datensicherheitsangaben,
      **Seite zum Löschen der Konto-Daten** (Entwurf
      `AppStore/konto-loeschen-seite-entwurf.html`, noch nicht veröffentlicht),
      Screenshots und Grafiken (`Android/store/`), `mapping.txt` je Upload.
- [ ] Android "Konto löschen" wie iOS angleichen: Daten bleiben auf dem
      Gerät (PR 182, offen).
- [ ] **Pro auf dem Server prüfen**, damit "Pause nach 7 Tagen" beim Teilen
      wirkt (`SharingAccess`); Entwurf `supabase/design/pro-pruefung.md`,
      Pro bleibt ohne Zwang.
      Umsetzung siehe den nächsten Punkt (RevenueCat, Mischform).
- [ ] **Pro-Abwicklung im Januar 2027 auf Mischform mit RevenueCat umstellen**
      (Beschluss 05.12.2026): RevenueCat liefert nur den Kaufstatus (SDK
      iOS/Android, Webhook nach Supabase), die Durchsetzung bleibt in der
      eigenen Datenbank (`supabase/design/pro-pruefung.md`). Nicht in 1.6.2,
      kein Zahlungsweg-Wechsel vor dem Konto-Übergang am 31.12.2026. Vorher:
      Datenschutzerklärung, App-Store-Datenschutzangaben und Play-
      Datensicherheit anpassen, Auftragsverarbeitungsvertrag lesen und
      ablegen; Pascal richtet Konten und Schlüssel selbst ein. Offene Frage:
      SDK-Start erst nach Anmeldung (Nutzer ohne Konto). Plan:
      `Vergleich-RevenueCat-Eigenbau-2026-12-05.md`.
- [ ] Supabase auf **Pro** wechseln (ab 25 $ im Monat) spätestens, wenn Fremde
      ein Konto anlegen oder die ersten Abos kommen (Entscheidung 02.12.2026).
      Risiko bis dahin: Pause nach einer Woche ohne Zugriff, keine Sicherung,
      nur 1 GB Speicher für alle Belege (Free). Pro: 8 GB Datenbank, 100 GB
      Speicher, tägliche Sicherung, 7 Tage.
- [ ] Beim Wechsel auf Supabase Pro vorher die Texte zu Sicherungen ändern: die
      Seite `pasukistudio.de/apps/elyra-budget/konto-loeschen/`, die
      Datenschutzerklärung und die Angaben bei Google Play sagen "Wir legen
      keine Server-Sicherungen an"; das gilt nur im kostenlosen Tarif.
- [ ] Auftragsverarbeitungsvertrag mit Supabase (gilt automatisch, Fassung 2
      vom 01.12.2026): eine Kopie aufbewahren, Liste der Unterauftragnehmer
      ansehen und die Benachrichtigung bei Änderungen abonnieren
      (supabase.com/legal/customer-resources/subprocessor-list).
- [ ] Bei vielen Nutzern vom Supabase-Mailversand (30 pro Stunde) auf einen
      Versanddienst wechseln.
- [ ] Händleradresse im App Store (Gesetz über digitale Dienste): am 03.12.2026
      auf die Mietadresse c/o Impressumservice Dein-Impressum, Stettiner
      Str. 41, 35410 Hungen umgestellt, Nachweise hochgeladen, Status "In
      Prüfung". Danach prüfen, ob die Produktseite die neue Adresse zeigt.
- [ ] Store-Seite: zweite Keyword-Liste über "Englisch (UK)" prüfen; Bild zum
      gemeinsamen Haushalt fehlt (braucht echtes Teilen); Beschreibung
      (`AppStore/beschreibung.txt`) mit der Umstellung anpassen (iCloud),
      **zu prüfen**, ob noch nötig.
- [ ] Beobachten: einmaliger Absturz in der Test-App beim Teilen
      (01.12.2026), ohne Absturzbericht.

## Aufräumen nach dem 31.12.2026 (iCloud-Übergang endet)

Dann ist die Umstellung für Bestandskunden vorbei; Code und Schalter dafür
entfernen:

- [ ] iCloud-/CloudKit-Pfade für geteilte Bereiche: `importAcceptedShare`
      (`SharedBudgetAreaService`), `updateSharedArea`,
      `SharedBudgetAreaDeletion.latestDate(for:)` und was daran hängt;
      CloudKit-Schema `SharedBudgetReceipt` ist damit erledigt (bewusst nie
      angelegt).
- [ ] Übergangsstufen und Assistent (`SwitchStage`, Hinweise, Umstellungs-
      assistent, `AccountSwitchHints`), Übergangstexte in "Neu in" und
      Einführung.
- [ ] macOS-Zweige im Code entfernen.
- [ ] Den Übersetzungsschalter `ACCOUNT` entfernen (Konto ist dann immer da)
      und `ProAccessManager.requiresMacPro`.
- [ ] Die Sicherung vor der Umstellung liegt in den App-Dokumenten, die man in
      "Dateien" nicht sieht; auffindbar nur, wenn man sie beim Umstellen
      geteilt hat. Vor dem Entfernen des Assistenten entscheiden, ob das so
      bleibt.

## Später

- [ ] Weitere Märkte (vorerst nur Deutschland): Verfügbarkeit für App, Abos
      und Lifetime erweitern, vorher Sprachen, Preise und Rechtstexte prüfen.
- [ ] Feedback neu ordnen (die bisherige Tabelle erlaubt nur anonyme Sitzungen).
- [ ] Beim Datenumzug Einträge ohne Budgetbereich einem Haushalt zuordnen.
- [ ] Web-App für Android-Nutzer am PC; eigene Mac-App erst nach iOS und
      Android.
- [ ] Bei starkem Wachstum PowerSync neu bewerten.
- [ ] Bestehende Fixkosten und Sparziele lassen sich nicht in einen anderen
      Bereich verschieben.
- [ ] Ob ein Bereich über das Konto geteilt ist, weiß die App nicht; nach der
      Umstellung fragt sie deshalb bei jedem Verschieben nach.
- [ ] Dass "Persönlich" privat bleibt, prüft nur die App, nicht der Server.
- [ ] Ein eingespieltes Backup holt gelöschte Einträge nur auf dem Gerät
      zurück; im Konto bleiben sie gelöscht, ohne Hinweis. Ein Gerät ohne
      Gedächtnis des Abgleichs (etwa nach dem Einspielen eines Backups) legt
      einen gelöschten Bereich im Konto neu an.
- [ ] Neues iPhone ohne iCloud-Schlüsselbund und ohne Backup bleibt eine Lücke
      bei "Willkommen zurück", bis iCloud ganz entfällt.
- [ ] Beleggrenze für Free: bewusst vorerst keine (Entscheidung 02.12.2026);
      `supabase/design/receipt-limit-free.sql` bleibt unausgeführt.
- [ ] Offene Befunde aus dem Test 05.12.2026 (`Test-iOS-2026-12-05.md`):
      Vorschau in Budget- und Sparziel-Editor zeigt 0,00 für vorhandene
      Einträge; Monats-Wischgeste löst beim Scrollen nahe der Kopfzeile aus.
- [ ] Sicherungen beim Kontowechsel (Android): Aufbewahrung der letzten 5 und
      Löschen der gerade geschriebenen Datei bei Uhr zurück (siehe Test-Bericht).

## Erledigt (Überblick)

Konto-Release und Veröffentlichung:
- [x] Version 1.6.0 (Build 1.6.1) am 02.12.2026 eingereicht, am 03.12.2026 im
      App Store; Zweig `release/1.6.0` in `main` (PR 96).
- [x] Konto, Abgleich und Umstellung sind nicht mehr nur Debug: Schalter
      `ACCOUNT` im Release-Projekt gesetzt; `SwitchStage.releaseDeadline` =
      31.12.2026; Hinweis in der Einführung (`readyDescription`) hängt an
      `#if ACCOUNT`, nicht mehr an `DEBUG`.
- [x] Neue Nutzer ohne iCloud-Möglichkeit bekommen nur das Konto (Entscheidung
      02.12.2026); Bestandskunden behalten den Übergang bis 31.12.2026.
- [x] Konto in der App löschen (gebaut, in der Datenbank, mit Testkonto
      durchgespielt) und Apple-Anmeldung widerrufen (Funktion `revoke-apple`,
      Test-App und Store-App geprüft, Schlüssel `235FHHYZ2M`, Secrets mit
      `_STORE`; `supabase/design/apple-widerruf.md`).
- [x] App-Datenschutz in App Store Connect eingetragen und veröffentlicht
      (02.12.2026, 6 Datentypen, verknüpft, kein Tracking); Datenschutz-
      erklärung auf der Website um Konto/Supabase ergänzt (02.12.2026).
- [x] App-Review: Hinweise in `AppStore/pruefer-hinweise.txt` (Konto
      freiwillig, jede Funktion ohne Konto prüfbar); 1.6.0 wurde freigegeben.
- [x] Gelöschte Einträge werden nach 30 Tagen auf dem Server geleert
      (`purge-deleted.sql`, Auftrag läuft nachts).
- [x] Bereich löschen: Belegdateien erst nach dem Bereich entfernen
      (`delete-household.sql`, 04.12.2026 auf der Produktion, 9 Prüffälle).
- [x] Eigener Mailversand über `support@pasukistudio.de` (IONOS, 02.12.2026).
- [x] Auftragsverarbeitungsvertrag mit Supabase gilt automatisch (gelesen
      02.12.2026).
- [x] Testdaten und Testkonten bei Supabase aufgeräumt (02.12.2026).
- [x] Zweig `feature/data-access-layer` ist in `main` (Schreibzugriffe laufen
      über Repositories; Zweig auf dem Server nicht mehr vorhanden).
- [x] Website seit 01.12.2026 live (Update zusammen mit 1.5.5).

Umstellung, Abgleich, Teilen (am 01.12./04.12.2026 mit echten Konten geprüft,
Einzelheiten in `supabase/design/`): Hinweise und Assistent, Bereinigung
doppelter Buchungen, iCloud-Spiegelung nach der Umstellung aus, Abmelden und
Neuinstallation ("Willkommen zurück"), Belege (Hochladen, Verschieben,
Entfernen, zweites Gerät, Grenzen 2 MB / 1 GB), Name/Darstellung/Farbe,
Teilen und Beitreten, Mitgliederliste, Verlassen, Entfernen, Verwaltung
übergeben, Bereich überall löschen, Monatsbudget neu setzen
(`revive-deleted.sql`), `area-ownership.sql`, `receipts.sql`.
Nachgestellt: iCloud-Spiegelung und neuer Abgleich vertragen sich bei mehreren
eigenen Geräten nicht (`sync.md`). Eigener Abgleich statt SwiftData-Verlauf,
mit zwei Geräten und Echtdaten getestet (30.11.2026).

Pro und Store: Lifetime 74,99 € und 14 Tage Testphase für beide Abos,
"Paid Applications Schedule" angenommen; Store-Seite zu 1.5.2/1.5.5
(Werbetext, Untertitel, Keywords, Screenshots, Beschreibung, Neues in dieser
Version), 1.5.2 und 1.5.5 veröffentlicht; Bewertungsabfrage erst nach 5 Tagen,
5 Starts, 8 Buchungen.

Fehler und Verbesserungen bis 1.5.5 (alle behoben): Beträge aus CSV/Onboarding,
Rückerstattung und Pro, Abgleich bei Änderungen während des Laufs,
ausgelassene und gelöschte automatische Fixkosten, iCloud-Schema nach
Production, Tastatur und Budgetauswahl, Belegansicht und Kamera/Galerie/Dateien,
Buchungen zwischen Bereichen verschieben, Bereichsseite und Sortierung,
Plus-Menü der Übersicht, "Persönlich" nicht teilbar und Name gesperrt,
"Teilen & Mitglieder", Ausgabenverteilung, "Nächste Fixkosten", Einführung auf
vier Seiten, neues Icon und Store-Bilder, Grün der Website als Standardfarbe,
Bereichsmenü mit Haken.
