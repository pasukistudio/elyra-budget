# Offene Punkte

Stand: 01.12.2026

## Konto-Release vorbereiten (Zweig `feature/account-release`, 02.12.2026)

Der Konto-Code hängt nicht mehr an `DEBUG`, sondern am Übersetzungsschalter
`ACCOUNT`. Er ist gesetzt für **Debug** und **TestFlight**, **nicht** für
**Release** (App Store). Entwicklerwerkzeuge (Umstellungsstufe wählen,
Konto-Werkzeuge, Pro testen, Beispieldaten) bleiben nur im Debug-Build.

- Builds außer Debug starten in der Übergangsstufe B
  (`SwitchStage.standard`): Seite beim ersten Start, Hinweis, Assistent.
- Für den App Store: in den Build-Einstellungen von `Release`
  `SWIFT_ACTIVE_COMPILATION_CONDITIONS = "ACCOUNT $(inherited)"` setzen, vorher
  das Enddatum `SwitchStage.releaseDeadline` eintragen. Sonst nichts.
- TestFlight-Version für Freunde: noch **nichts hochgeladen**, Versionsnummer
  unverändert (1.5.5). Vor dem Hochladen mit dem Nutzer absprechen (neue
  Build-Nummer, "Neu in"-Text, Datenschutzangaben, siehe unten).
- Beleggrenze für Free: bewusst **vorerst keine** (Entscheidung 02.12.2026).
  `supabase/design/receipt-limit-free.sql` bleibt unausgeführt; im Blick behalten,
  dass der Speicher insgesamt 1 GB beträgt (Free).

## Vor einer Veröffentlichung Pflicht

- [ ] Beim Konto-Löschen auch die Apple-Anmeldung widerrufen (Apple verlangt
      das): gebaut und eingerichtet (02.12.2026: Schlüssel, Secrets, Funktion
      `revoke-apple`, siehe `supabase/design/apple-widerruf.md`). Mit einem
      Testkonto geprüft: Apple hat den Widerruf angenommen. Für die Store-App
      (eigene Haupt-ID, eigener Schlüssel `235FHHYZ2M`, Secrets mit `_STORE`)
      am 02.12.2026 mit dem TestFlight-Build 1.6.0 geprüft: Anmeldung und
      Konto löschen gingen, Funktion antwortete 200. `Sign in with Apple` für die Store-App-ID ist eingerichtet
      (eigene Haupt-ID, nicht gruppiert).
- [x] Konto in der App löschen: gebaut und in der Datenbank angelegt
      (Test-App). Geteilte Bereiche gehen an das dienstälteste Mitglied. Am
      02.12.2026 mit einem Testkonto (Sophies iPad) durchgespielt: Abbrechen
      bei Apple löscht nichts, Löschen ohne eingerichteten Apple-Schlüssel
      zeigt den Hinweis zum Selbst-Beenden, die Daten bleiben auf dem Gerät.
      Der Widerruf selbst ist damit noch nicht geprüft.
- [x] Version 1.6.0 (Build 1.6.1) am 02.12.2026 um 18:04 zur App-Prüfung
      eingereicht und am 03.12.2026 im App Store. Übergangsfrist für
      Bestandskunden bis 31.12.2026. Der Zweig release/1.6.0 ist in main
      (PR 96).
- [ ] Nach dem Release beobachten: neue Konten, Fehler und das Mail-Limit
      (30 pro Stunde) in Supabase; Free-Tarif bis zu den ersten Abos.
- [x] Neue Nutzer ohne iCloud-Möglichkeit (Entscheidung 02.12.2026): wer die
      App ohne vorhandene iCloud-Daten der App installiert, bekommt keine
      Umstellungsseite und keine iCloud-Option, nur das Konto. Bestandskunden
      behalten den Übergang bis **31.12.2026**. Gebaut und in Unit-Tests
      geprüft; TestFlight-Build **1.6.1** (Version 1.6.0) hochgeladen am
      02.12.2026. Frische Installation mit TestFlight 1.6.1 geprüft
      (02.12.2026): keine iCloud-Option sichtbar. Ein Bestandskunde, der die App
      offline auf einem neuen iPhone erstmals startet, zählt als neu.
      Hinweis: Der UI-Test zum Umstellungs-Assistenten wackelt im Gesamtlauf,
      einzeln läuft er grün.
- [ ] Entwurf für Datenschutzerklärung, App-Store-Angaben und
      `PrivacyInfo.xcprivacy` prüfen: `AppStore/konto-datenschutz-entwurf.md`
      (01.12.2026, nicht rechtlich geprüft).
- [x] Gelöschte Einträge werden nach 30 Tagen auf dem Server geleert
      (`purge-deleted.sql`, 6 Prüffälle erfüllt, Auftrag `purge-deleted` läuft
      nachts, 01.12.2026).
- [x] Bereich löschen: Belegdateien erst nach dem Bereich entfernen
      (`supabase/design/delete-household.sql`, am 04.12.2026 auf der
      Produktion ausgeführt, 9 Prüffälle `true`, keine Testdaten übrig, beide
      Funktionen nur für `authenticated`). Die App nutzt die Funktion jetzt in
      dieser Reihenfolge (`AreaDeletionOrder`). Offen: mit einem echten Konto
      einen geteilten Bereich löschen (Handtest).
- [x] Datenschutzerklärung auf der Website um Konto/Supabase ergänzt und
      veröffentlicht (02.12.2026).
- [x] App-Datenschutz in App Store Connect (eingetragen und veröffentlicht am 02.12.2026, 6 Datentypen, verknüpft, kein Tracking) erst **direkt beim Einreichen von
      1.6.0** eintragen (Entscheidung 02.12.2026): die Angaben gelten sofort
      und für die ganze App, 1.5.5 ist schon im Verkauf. Tabelle im Entwurf
      `AppStore/konto-datenschutz-entwurf.md`. Davor ergänzen, später auch um den Mailversand. Auch Belegfotos liegen dann
      dort.
- [x] Auftragsverarbeitungsvertrag mit Supabase: Er gilt für alle
      Organisationen automatisch als Teil der Nutzungsbedingungen, auch im
      kostenlosen Tarif; eine Unterschrift ist nicht nötig und die
      Standardvertragsklauseln sind eingeschlossen (gelesen am 02.12.2026,
      Fassung 2 vom 01.12.2026). Noch zu tun: eine Kopie aufbewahren, die
      Liste der Unterauftragnehmer ansehen und die Benachrichtigung bei
      Änderungen abonnieren, beides unter
      supabase.com/legal/customer-resources/subprocessor-list.
- [ ] Datensicherung klären: Die kostenlose Stufe hat keine Sicherungen; Pro
      sichert täglich und hebt 7 Tage auf. Siehe Tarif unten.
- [ ] Beim Wechsel auf Supabase Pro die Texte zu Sicherungen ändern (03.12.2026):
      Die Seite `pasukistudio.de/apps/elyra-budget/konto-loeschen/` und die
      Datenschutzerklärung sagen jetzt: "Wir legen keine Server-Sicherungen an.
      Gelöschte Daten liegen deshalb nicht in Sicherungskopien weiter." Das
      stimmt nur im kostenlosen Tarif. Mit Pro (tägliche Sicherung, 7 Tage)
      bleiben gelöschte Daten bis zu 7 Tage in Sicherungen; beide Texte müssen
      vorher angepasst sein, auch die Angaben bei Google Play zur Datenlöschung.
- [x] Eigener Mailversand eingerichtet (02.12.2026): über das IONOS-Postfach
      `support@pasukistudio.de` (`smtp.ionos.de`, Port 587), Absender "Elyra
      Budget"; beide Vorlagen zeigen den Code. Geprüft: Mail kam an, Anmeldung
      und Konto löschen mit einem E-Mail-Konto gingen. Supabase begrenzt auf 30
      Mails pro Stunde (anpassbar); bei vielen Nutzern auf einen Versanddienst
      wechseln.
- [ ] App-Review: Die Prüfer brauchen einen Weg zur Anmeldung. Mit Code per
      Mail geht das nicht ohne Weiteres; Hinweis in `AppStore/pruefer-hinweise.txt`
      (Konto ist freiwillig) oder ein Demokonto vorsehen.

- [ ] Konto, Abgleich und Umstellung stecken nur im Debug-Build: für die
      Veröffentlichung freischalten, Enddatum der Übergangszeit setzen
      (`SwitchStage.releaseDeadline`). Auch der Hinweis in der Einführung
      (`readyDescription` in `OnboardingView+Pages.swift`: ohne Konto kein
      Abgleich zwischen Geräten) steht noch hinter `#if DEBUG`.
- [x] Kontoseite in den Einstellungen gebaut (Debug-Build); die
      Testwerkzeuge stehen unter "Konto-Werkzeuge" (01.12.2026).
- [ ] Kontoseite im angemeldeten Zustand auf einem echten iPhone prüfen.
- [x] Beim Teilen, Beitreten und im Assistenten steht, dass die anderen den
      Namen sehen (01.12.2026).
- [x] Testdaten und Testkonten bei Supabase aufgeräumt (02.12.2026): das
      einzige Konto samt Bereichen, Einladungen und Buchungen gelöscht, alle
      Tabellen leer. Die Apple-Anmeldung der Test-App kann in den Apple-ID-
      Einstellungen unter "Mit Apple anmelden" entfernt werden.
- [ ] Zweig `feature/data-access-layer` nach `main` übernehmen.

- [ ] App-Datenschutzangaben in App Store Connect vor dem Konto-Release
      wieder ändern. Seit 01.12.2026 steht dort "Keine Daten erfasst". Mit
      Konto: E-Mail, Name, Nutzer-ID, sonstige Finanzinformationen, Fotos,
      sonstige Inhalte; mit der Identität verknüpft, App-Funktion, kein
      Tracking. Dazu `PrivacyInfo.xcprivacy` und die Datenschutzerklärung.

## Umstellung für bestehende Nutzer

- [ ] Nutzer in der App ankündigen, anleiten und durch die Umstellung führen,
      mit Übergangszeit; Backup automatisch
      (`supabase/design/umstellung-nutzer.md`).
- [x] Hinweise und Assistent gebaut (Debug-Build).
- [x] Assistent mit echter Anmeldung auf zwei Geräten durchgespielt, inklusive
      Bereinigung doppelter Buchungen (30.11.2026).
- [x] Geprüft (nachgestellt), ob iCloud-Spiegelung und neuer Abgleich sich bei
      mehreren eigenen Geräten vertragen: nein, doppelte Einträge und
      Belegverlust möglich (`supabase/design/sync.md`).
- [x] iCloud-Spiegelung nach der Umstellung abgeschaltet (ab dem nächsten
      Start); die Bereinigung behält Belege (01.12.2026).
- [x] Auf einem echten iPhone geprüft: Bestand bleibt, Neues wird nicht mehr
      gespiegelt (01.12.2026).
- [x] Nach Abmelden oder Konto löschen bleibt iCloud aus (01.12.2026).
- [x] Wer umgestellt hat und abgemeldet ist, sieht in der Übersicht, dass
      nichts abgeglichen wird, und meldet sich von dort an (01.12.2026,
      Debug-Build, im Simulator). Ohne Netz gilt man nicht als abgemeldet.
- [x] Auf dem iPhone geprüft (01.12.2026): ohne Netz bleibt man angemeldet,
      Abmelden zeigt den Hinweis, wieder anmelden mit Apple geht.
- [x] Neuinstallation oder neues iPhone nach der Umstellung: Vermerk im
      Schlüsselbund, Seite "Willkommen zurück" holt die Daten aus dem Konto
      (01.12.2026). Neues iPhone ohne iCloud-Schlüsselbund und ohne Backup
      bleibt eine Lücke, bis iCloud ganz entfällt.
- [ ] Das auf einem echten Gerät mit echter Anmeldung durchspielen.
- [x] Belege werden abgeglichen (01.12.2026, gegen nachgebildeten Server
      getestet).
- [x] `supabase/design/receipts.sql` ausgeführt, 4 Prüffälle erfüllt
      (01.12.2026).
- [x] Echten Beleg hochgeladen, nach dem Verschieben in einen anderen Bereich
      (01.12.2026).
- [x] Beleg kam nach dem Beitritt auf einem zweiten iPhone an (01.12.2026).
- [x] Entfernen eines Belegs auf zwei iPhones echt geprüft (01.12.2026). Der kostenlose Speicher ist begrenzt (1 GB).
- [x] Grenzen für Belege eingebaut: stärker verkleinert, 2 MB, 1 GB je Haushalt.
- [ ] Lesbarkeit der stärker verkleinerten Fotos an einem echten Beleg prüfen
      (wirkt auch ohne Konto ab der nächsten Version).
- [ ] Supabase-Pro erst mit den ersten Abos (Entscheidung 02.12.2026): Solange
      nur bekannte Nutzer ein Konto haben, bleibt es beim kostenlosen Tarif.
      Konto und Abgleich sind für alle frei, Pro bleibt für Teilen, Belege
      usw. Wechsel auf Pro (ab 25 $ im Monat) spätestens, wenn Fremde ein
      Konto anlegen oder die ersten Abos kommen. Risiko bis dahin: Pause nach
      einer Woche ohne Zugriff, keine Sicherung.
      Stand 02.12.2026: Der kostenlose Tarif pausiert Projekte nach einer
      Woche ohne Zugriff, hat keine Sicherungen und nur 1 GB Speicher für alle
      Belege zusammen (die App rechnet 1 GB je Bereich). Pro: 8 GB Datenbank,
      100 GB Speicher, 100 000 aktive Nutzer, tägliche Sicherung 7 Tage. Die
      Organisation steht auf Free mit Ausgabenlimit. Kaufen kann nur der
      Kontoinhaber.
- [x] Name, Darstellung und Farbe werden abgeglichen (01.12.2026,
      Debug-Build, gegen nachgebildeten Server getestet). Alles andere bleibt
      auf dem Gerät.
- [ ] Das auf zwei Geräten mit echtem Konto prüfen.
- [x] Teilen und Beitreten über das Konto in der Bereichsverwaltung
      (01.12.2026, Debug-Build). Mit echter Anmeldung von dort noch zu prüfen.
- [x] Mitgliederliste, "Bereich verlassen" und Entfernen unter "Teilen &
      Mitglieder" (01.12.2026, Debug-Build). Verlassen mit echten Konten geprüft;
      Entfernen durch den Eigentümer noch nicht.
- [x] Wer entfernt wurde oder dessen Bereich gelöscht wurde, sieht auf der
      Kontoseite den Hinweis mit "Behalten" und "Vom Gerät löschen" (geprüft
      01.12.2026).
- [x] Wer einen Bereich verwaltet, kann ihn überall löschen oder an ein
      Mitglied übergeben; die Rückfrage nennt, was verschwindet (01.12.2026,
      Debug-Build, gegen nachgebildeten Server getestet).
- [x] `supabase/design/area-ownership.sql` ausgeführt, 9 Prüffälle erfüllt
      (01.12.2026).
- [x] Bereich überall löschen auf dem iPhone mit echtem Konto geprüft: Rückfrage
      passt, der Bereich bleibt nach dem Abgleich weg (01.12.2026).
- [x] Mit zwei echten Konten (iPhone und Sophies iPad) geprüft (01.12.2026):
      Einladen und Beitreten über den Assistenten, Mitgliederliste mit Namen,
      Verwaltung übergeben und zurückgeben.
- [x] Ebenfalls geprüft (01.12.2026): Mitglied entfernen und Bereich überall
      löschen mit anderem Mitglied (Hinweis "nicht mehr in deinem Konto",
      Behalten), "Willkommen zurück" auf Sophies iPad samt Name und
      Erscheinungsbild aus dem Konto.
- [ ] Ein Gerät ohne Gedächtnis des Abgleichs (etwa nach dem Einspielen eines
      Backups) legt einen gelöschten Bereich im Konto neu an.
- [ ] Die Sicherung vor der Umstellung liegt in den App-Dokumenten, die man in
      "Dateien" nicht sieht; auffindbar ist sie nur, wenn man sie beim
      Umstellen geteilt hat.
- [ ] Namen der Mitglieder liegen in `profiles`: in die Datenschutzerklärung.

## Pro

- [ ] Käufe auf dem Server prüfen, damit "Pause nach 7 Tagen" beim Teilen
      wirkt (`SharingAccess`).
- [x] Lifetime auf 74,99 € und 14 Tage Testphase für beide Abos eingerichtet.
- [x] Neue Fassung der "Paid Applications Schedule" angenommen.

## Store-Seite

- [x] Werbetext geändert (30.11.2026).
- [x] Entwurf 1.5.1 angelegt, neue Keywords und Untertitel
      `Fixkosten, Sparen, Gemeinsam` eingetragen (30.11.2026).
- [x] 1.5.2 zur Prüfung eingereicht (30.11.2026, Veröffentlichung manuell).
- [ ] Nach der Freigabe 1.5.2 veröffentlichen. Erst dann wirken Untertitel und
      Keywords.
- [ ] Zweite Keyword-Liste über "Englisch (UK)" prüfen.
- [x] Um eine Bewertung wird erst nach 5 Tagen, 5 Starts und 8 Buchungen
      gebeten (wirkt mit der nächsten Version).
- [x] Neue Screenshots erzeugt (`AppStore/Screenshots`, nicht im Git). Erneut:
      Testlauf `ElyraBudgetScreenshotTests` mit `ELYRA_SCREENSHOTS=1`, danach
      `swift scripts/appstore/compose.swift`.
- [x] Screenshots in den Entwurf 1.5.2 hochgeladen (30.11.2026).
- [ ] Ein Bild zum gemeinsamen Haushalt fehlt noch (braucht echtes Teilen).
- [x] Neue Beschreibung (`AppStore/beschreibung.txt`) im Entwurf (jetzt 1.5.2).
- [x] "Neues in dieser Version" geschrieben (`AppStore/neues-1.5.2.txt`).
- [ ] Beschreibung mit der Umstellung anpassen (iCloud).

## Fehler in der App

- [x] Beträge aus CSV und Onboarding werden in deutscher und englischer
      Schreibweise richtig gelesen.
- [x] Eine Rückerstattung schaltet Pro nicht mehr ab, wenn noch ein anderes
      Produkt gültig ist.
- [x] Veraltete Fußnote auf der Kaufseite entfernt.
- [x] Abgleich: Änderungen während eines laufenden Abgleichs gingen verloren.
- [x] Ausgelassene automatische Fixkosten standen weiter als geplant in
      Übersicht und Verlauf.
- [x] Prognose-Mitteilungen gehören jetzt zu Pro.

- [x] Gelöschte automatische Buchungen entstehen nicht mehr neu (Feld
      `skippedOccurrences`).
- [x] iCloud-Schema nach Production übertragen (30.11.2026): neue Felder bei
      Fixkosten, Sparzielen und Sparbeiträgen sowie der Typ für Gelöschtes in
      geteilten Bereichen.

- [x] Budgetauswahl war bei offener Tastatur abgeschnitten (Buchung und
      Fixkosten); die Tastatur schließt jetzt (nach 1.5.2).

- [x] Beleg hinzufügen bietet Kamera, Galerie und Dateien (nach 1.5.2). Neu ist
      die Kamera-Berechtigung.

- [x] Die Belegansicht ließ sich nur durch Herunterwischen schließen; jetzt mit
      "Fertig" (nach 1.5.2).

- [x] Buchungen lassen sich über "Budgetbereich" in einen anderen Bereich
      verschieben (nach 1.5.2). Sie bekommen dabei eine neue ID; Buchungen aus
      Fixkosten oder Sparzielen bleiben.
- [ ] Ob ein Bereich über das Konto geteilt ist, weiß die App nicht; nach der
      Umstellung fragt sie deshalb bei jedem Verschieben nach.

- [x] Jeder Bereich hat eine Seite mit allen Einstellungen, erreichbar über das
      Menü oben links und per Tipp in "Bereiche verwalten"; Sortieren über
      "Reihenfolge" (nach 1.5.2).

- [x] "Neue Fixkosten", "Neues Sparziel" und "Neue freie Rücklage" im Plus-Menü
      der Übersicht taten nichts, solange der Reiter nie geöffnet war; behoben
      (nach 1.5.2).
- [x] Neue Buchung öffnet das Zahlenfeld, Buchungen in der Übersicht sind
      antippbar, ein Hinweis sagt, was zum Speichern fehlt (nach 1.5.2).
- [x] Bereich beim Anlegen von Fixkosten wählbar, kürzere Überschriften, eigener
      Text beim Start ohne iCloud-Konto (nach 1.5.2).
- [ ] Bestehende Fixkosten und Sparziele lassen sich nicht in einen anderen
      Bereich verschieben.

- [x] "Persönlich" lässt sich nicht mehr teilen (nach 1.5.2). Erkannt am Namen.
- [x] Der Name "Persönlich" ist gesperrt, ein zweiter Bereich kann nicht so
      heißen.
- [ ] Dass "Persönlich" privat bleibt, prüft nur die App, nicht der Server.

- [x] "Teilen & Mitglieder" schloss sich beim ersten Tippen sofort wieder;
      behoben (01.12.2026).
- [ ] Einmaliger Absturz in der Test-App beim Teilen (01.12.2026), ohne
      Absturzbericht. Beobachten.

Beim Durchspielen im Simulator gefunden und behoben (01.12.2026, nach 1.5.2):

- [x] Neue Nutzer hatten nach der Einführung keinen Bereich ausgewählt.
- [x] Im Filter der Buchungen schaltete sich beim Auswählen unbemerkt ein
      Tagesfilter ein.
- [x] "Ausgabenverteilung" zeigte mehr Anteile als Einträge; der Rest heißt
      jetzt "Weitere".
- [x] "Nächste Fixkosten" rechnete den 1. des Folgemonats mit.
- [x] Doppelte Überschrift "Akzentfarbe"; zwei Knöpfe beim Sortieren der
      Bereiche.

Danach verbessert:

- [x] Der Balken unter "Budgetstatus" füllt sich nach Verbrauch.
- [x] Die Budgetseite hat einen Knopf "Bearbeiten".
- [x] Die Beispielbuchung der Einführung ist nur noch auf Wunsch an.
- [x] Einführung auf vier Seiten gekürzt, Name freiwillig.
- [x] "Neu in Elyra Budget" erscheint einmal nach dem Update und steht in den
      Einstellungen. Bei jeder Version mit Neuem `WhatsNew` anpassen.

## Für 1.5.5

- [x] Grün der Website ist die Standardfarbe; wer eine eigene Farbe gewählt
      hat, behält sie (01.12.2026).
- [x] Neues App-Icon (Geldbörse).
- [x] Neue Store-Bilder in `AppStore/Screenshots` (iPhone und iPad).
- [x] Store-Bilder in App Store Connect hochgeladen.
- [x] 1.5.5 veröffentlicht (01.12.2026).
- [x] `WhatsNew` und die "Neu in"-Texte auf 1.5.5 angepasst; 1.5.4 wird durch
      1.5.5 ersetzt.
- [ ] Website erst zusammen mit diesem Update veröffentlichen.

- [x] Das Bereichsmenü zeigt am aktuellen Bereich einen Haken und die Icons in
      der Bereichsfarbe (01.12.2026, nach 1.5.5, wirkt mit der nächsten
      Version; für "Neu in Elyra Budget" vormerken).

## Eigener Abgleich

- [x] Neu gesetztes Monatsbudget und neu gebuchte manuelle Fixkosten
      verschwanden beim Abgleich, weil die abgeleitete ID auf dem Server
      gelöscht blieb. In der App behoben (01.12.2026, gegen nachgebildeten
      Server getestet).
- [x] `supabase/design/revive-deleted.sql` ausgeführt, 4 Prüffälle erfüllt
      (01.12.2026). Auf dem iPhone mit echtem Konto geprüft: Monatsbudget
      entfernen und neu setzen bleibt erhalten (01.12.2026).
- [ ] Ein eingespieltes Backup holt gelöschte Einträge nur auf dem Gerät
      zurück; im Konto bleiben sie gelöscht, ohne Hinweis.

- [x] Versuch mit dem SwiftData-Verlauf, danach eigener Abgleich gebaut
      (`supabase/design/sync.md`).
- [x] Mit zwei Geräten getestet, auch mit einer Kopie echter Daten
      (30.11.2026).
- [ ] Bei starkem Wachstum PowerSync neu bewerten.

## Für die aktuelle iCloud-Version

- [ ] Mit zwei Geräten und Konten testen: Sync geteilter Bereiche und "Auf mein
      iCloud-Konto verschieben".
- [ ] `SharedBudgetReceipt` fehlt im CloudKit-Schema (entsteht erst, wenn ein
      Beleg geteilt wird). Vor einer Nutzung anlegen, nach Production
      übertragen und für beide Typen den abfragbaren `recordName` prüfen.

## Später

- [ ] Weitere Märkte (vorerst nur Deutschland): Verfügbarkeit für App, Abos
      und Lifetime erweitern, vorher Sprachen, Preise und Rechtstexte prüfen.
- [ ] Feedback neu ordnen (die bisherige Tabelle erlaubt nur anonyme Sitzungen).
- [ ] Beim Datenumzug Einträge ohne Budgetbereich einem Haushalt zuordnen.
- [ ] Web-App für Android-Nutzer am PC; eigene Mac-App erst nach iOS und Android.
- [ ] Händleradresse im App Store (Gesetz über digitale Dienste) am 03.12.2026 auf die Mietadresse c/o Impressumservice Dein-Impressum, Stettiner Str. 41, 35410 Hungen umgestellt, Nachweise hochgeladen; Status "In Prüfung". Apple schickt eine E-Mail; danach prüfen, ob die Produktseite die neue Adresse zeigt. Die Website (Impressum, Datenschutz) zeigt die Adresse schon.
