# Prüfliste: Konto auf zwei Geräten (Version 1.6.0, Store-App)

Ziel: mit echtem Konto und echten Daten prüfen, was bisher nur mit Testkonten
lief. Gerät A ist dein iPhone, Gerät B ein zweites Gerät (iPad oder zweites
iPhone) mit der Store-Version 1.6.0. Pro Schritt: Erwartung, dann Ergebnis
eintragen (ok / Fehler + was du gesehen hast).

Vorher: Sicherung auf Gerät A exportieren (Einstellungen > Datensicherung) und
in Dateien oder iCloud Drive ablegen.

## 1. Konto und Anmeldung
- [ ] Gerät A: Konto-Seite öffnen (Einstellungen). Erwartung: angemeldet, Name
      und Adresse stimmen, kein Fehlerhinweis.
- [ ] Gerät B: App frisch installieren, mit demselben Konto anmelden (Apple
      oder E-Mail-Code). Erwartung: keine iCloud-Option, "Willkommen zurück",
      deine Daten kommen herunter.
- [ ] Zahlen vergleichen: Monatsbudget, Anzahl Buchungen und ein Sparziel sind
      auf A und B gleich.

## 2. Änderungen in beide Richtungen
- [ ] A: neue Ausgabe anlegen. B: App öffnen. Erwartung: Ausgabe erscheint
      (ggf. nach Ziehen zum Aktualisieren).
- [ ] B: dieselbe Buchung ändern (Betrag). A: Betrag ist aktualisiert.
- [ ] B: Buchung löschen. A: Buchung verschwindet, kein Phantom bleibt.
- [ ] Beide Geräte ohne Netz: A ändert Buchung 1, B ändert Buchung 2, dann
      beide online. Erwartung: beide Änderungen sind auf beiden Geräten.
- [ ] Beide ändern dieselbe Buchung offline. Erwartung: eine Fassung gewinnt,
      keine Dublette, kein Absturz. Notiere, welche.

## 3. Budgets, Fixkosten, Sparziele
- [ ] A: neues Budget und eine Fixkost anlegen, B: beides sichtbar.
- [ ] A: Sparziel anlegen und Rücklage buchen, B: Stand gleich.
- [ ] Fixkost-Buchung fällig machen (Datum vorstellen ist nicht nötig, sonst
      am Fälligkeitstag prüfen): Erwartung: nur eine Buchung, keine doppelte
      von beiden Geräten.

## 4. Belege (Pro)
- [ ] A: Beleg an eine Buchung hängen (echtes Foto). B: Beleg erscheint,
      Lesbarkeit der verkleinerten Fotos ok (Text auf dem Bon lesbar?).
- [ ] A: Buchung löschen. B: Buchung weg, kein Fehler.

## 5. Teilen und zweite Person (nur mit Sophie)
- [ ] Bereich teilen (Pro) und Code an Sophie. Sophie tritt bei. Beide sehen
      Name und Buchungen des anderen.
- [ ] Sophie ändert eine Buchung, du siehst sie.
- [ ] Mitglied entfernen und Verwaltung übergeben wie am 01.12. wiederholen
      (kurz, nur ob alles noch geht).

## 6. Ränder
- [ ] Flugmodus an, Buchung anlegen, aus: wird nachgereicht.
- [ ] Gerät B: App beenden und nach einer Stunde öffnen: Anmeldung noch aktiv.
- [ ] Backup auf Gerät B einspielen (Test-Sicherung, nicht die echte): was
      passiert mit dem Konto-Stand? Hinweis notieren. Bekannte Schwäche: Ein
      Gerät ohne Gedächtnis legt einen gelöschten Bereich neu an.
- [ ] Anmeldung abmelden und wieder anmelden: Daten bleiben vollständig.

## 7. Zum Schluss
- [ ] Konto in der App löschen NICHT auf dem echten Konto testen. Dafür das
      Testkonto nehmen.
- [ ] Alles, was nicht ok war, mit Gerät, Uhrzeit und Foto an die Release-
      Sitzung geben.

## Ergebnis
Datum: ____  Gerät A: ____  Gerät B: ____
Fehler: ____
