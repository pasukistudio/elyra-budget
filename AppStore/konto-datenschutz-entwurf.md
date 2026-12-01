# Entwurf: Datenschutz zum Konto-Release

Stand 01.12.2026. **Entwurf, nicht rechtlich geprüft, nichts davon ist
veröffentlicht.** Erst zusammen mit dem Release verwenden; für 1.5.5 gilt der
bisherige Stand.

## Vorher klären

Diese Punkte stehen unten in [Klammern] oder hängen davon ab:

1. **Vertrag zur Auftragsverarbeitung mit Supabase** abschließen. Aus ihm
   ergeben sich Firmenangaben, Unterauftragnehmer und die Grundlage für
   Übermittlungen in Drittländer.
2. **Gelöschte Einträge bleiben auf dem Server.** Eine gelöschte Buchung wird
   heute nur als gelöscht markiert; Titel, Betrag und Notiz bleiben, bis der
   Bereich oder das Konto gelöscht wird. Empfehlung: den Inhalt nach einer
   30 Tagen auf dem Server entfernen (`supabase/design/purge-deleted.sql`).
   Solange das nicht ausgeführt ist, muss der Text es so sagen, wie er unten
   steht. Danach lautet der erste Punkt unter "Speicherdauer und Löschen":
   "Einzelne gelöschte Einträge werden als gelöscht markiert, damit andere
   Geräte davon erfahren; ihr Inhalt wird nach 30 Tagen vom Server entfernt,
   Belegdateien sofort."
3. **Tarif und Datensicherung:** Wie lange Supabase Sicherungen und
   Server-Protokolle aufbewahrt, hängt vom Tarif ab. Werte dort nachsehen.
4. **Mailversand (SMTP):** Anbieter nennen, sobald die E-Mail-Anmeldung geht.

## Datenschutzerklärung: Abschnitt "Elyra Budget"

Ersetzt den bisherigen Abschnitt in `pasukistudio-website/src/pages/datenschutz.html`.
Die bisherigen Sätze, Pasuki Studio betreibe keinen eigenen Server, erhalte die
Daten nicht und habe keinen Zugriff, treffen mit Konto **nicht mehr zu**.

---

**Ohne Konto.** Elyra Budget verarbeitet die Daten, die Sie selbst eingeben, zum
Beispiel Buchungen, Budgets, Fixkosten, Sparziele, Belege und, wenn Sie
möchten, Ihren Namen. Ohne Konto bleiben sie auf Ihrem Gerät. Solange Sie noch
nicht umgestellt haben und iCloud nutzen, werden sie über Apples
iCloud/CloudKit in Ihrem iCloud-Account gespeichert und zwischen Ihren Geräten
abgeglichen; dafür gelten die Datenschutzbestimmungen von Apple. Die App enthält
keine Werbung, kein Tracking und keine Analysedienste.

**Mit Konto.** Wenn Sie ein Konto anlegen, werden Ihre Daten zusätzlich auf
unserem Server gespeichert, damit sie zwischen Geräten und Mitgliedern
abgeglichen werden können:

- Anmeldung: Ihre E-Mail-Adresse (bei "Mit Apple anmelden" auf Wunsch eine von
  Apple erzeugte Weiterleitungsadresse) und eine Nutzerkennung.
- Profil und Darstellung: Anzeigename, Hell/Dunkel und Akzentfarbe.
- Inhalte: Budgetbereiche, Budgets, Buchungen mit Notizen, Fixkosten,
  Sparziele, Beiträge und Belegfotos oder Belegdateien.
- Mitgliedschaften und Einladungen (Einladungscodes nur als Prüfsumme).
- Technische Verbindungsdaten wie IP-Adresse und Zeitpunkt in Server-Protokollen.

Rechtsgrundlage ist Art. 6 Abs. 1 lit. b DSGVO.

**Dienstleister.** Den Server betreiben wir bei Supabase [Firma, Anschrift laut
Vertrag] als Auftragsverarbeiter. Die Datenbank und die Belege liegen in
Frankfurt am Main. [Unterauftragnehmer und Grundlage für Übermittlungen in
Drittländer laut Vertrag.] [E-Mails mit Anmeldecodes verschickt: Anbieter.]
Wir haben als Betreiber technisch Zugriff auf die gespeicherten Daten und nutzen
ihn nur, soweit es für Betrieb, Fehlerbehebung oder Ihre Anfrage nötig ist. Die
Daten sind bei der Übertragung verschlüsselt, aber nicht Ende-zu-Ende.

**Geteilte Budgetbereiche.** Wen Sie mit einem Einladungscode in einen Bereich
holen, sieht alles darin, einschließlich Notizen und Belegen, und kann es
ändern. Alle Mitglieder sehen den Anzeigenamen der anderen und seit wann sie
dabei sind. Wer den Bereich verwaltet, kann Mitglieder entfernen, die
Verwaltung übergeben oder den Bereich für alle löschen. Was bereits auf dem
Gerät eines Mitglieds liegt, bleibt dort. Der Bereich "Persönlich" kann nicht
geteilt werden.

**Speicherdauer und Löschen.**

- Einzelne gelöschte Einträge werden als gelöscht markiert, damit andere Geräte
  davon erfahren; ihr Inhalt bleibt auf dem Server, bis der Bereich oder das
  Konto gelöscht wird. Belegdateien werden entfernt.
- Löschen Sie einen Bereich überall, werden er und seine Daten vom Server
  entfernt.
- Löschen Sie Ihr Konto (in der App unter Einstellungen > Konto), werden Konto,
  Profil, Einstellungen und alle Bereiche entfernt, in denen sonst niemand ist.
  Geteilte Bereiche gehen mit ihrem Inhalt, auch mit Ihren Einträgen, an ein
  anderes Mitglied. Eine Anmeldung mit Apple wird widerrufen.
- Die Daten auf Ihren Geräten bleiben erhalten, bis Sie sie dort löschen.
- [Sicherungen und Protokolle: Aufbewahrungsdauer laut Tarif.]

**Auf dem Gerät.** Damit eine neu installierte App nach der Umstellung nicht auf
den alten iCloud-Stand zurückfällt, legt sie einen Vermerk im Schlüsselbund ab,
der über den iCloud-Schlüsselbund auch Ihre anderen Geräte erreichen kann.

---

Die Absätze zu Belegen/Kamera, Mitteilungen, Sicherungen und Export sowie
Käufen bleiben. Der Absatz zur iCloud-Freigabe entfällt, sobald niemand mehr
über iCloud teilt. Beim Absatz "Löschen" den Satz "Pasuki Studio hat darauf
keinen Zugriff" auf iCloud beschränken.

## App Store Connect: App-Datenschutz

Heute steht dort "Keine Daten erfasst". Mit Konto:

| Datentyp | Zweck | Mit Identität verknüpft | Tracking |
|---|---|---|---|
| Kontaktinfo: E-Mail-Adresse | App-Funktionalität | ja | nein |
| Kontaktinfo: Name | App-Funktionalität | ja | nein |
| Kennungen: Nutzer-ID | App-Funktionalität | ja | nein |
| Finanzinfos: Sonstige Finanzinfos | App-Funktionalität | ja | nein |
| Nutzerinhalte: Fotos oder Videos | App-Funktionalität | ja | nein |
| Nutzerinhalte: Sonstige Nutzerinhalte | App-Funktionalität | ja | nein |

## `PrivacyInfo.xcprivacy`

Erst für den Konto-Release ergänzen, neben den vorhandenen Einträgen:

```xml
<key>NSPrivacyCollectedDataTypes</key>
<array>
    <!-- Je Typ ein solcher Block -->
    <dict>
        <key>NSPrivacyCollectedDataType</key>
        <string>NSPrivacyCollectedDataTypeEmailAddress</string>
        <key>NSPrivacyCollectedDataTypeLinked</key>
        <true/>
        <key>NSPrivacyCollectedDataTypeTracking</key>
        <false/>
        <key>NSPrivacyCollectedDataTypePurposes</key>
        <array>
            <string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
        </array>
    </dict>
</array>
```

Typen: `NSPrivacyCollectedDataTypeEmailAddress`, `…Name`, `…UserID`,
`…OtherFinancialInfo`, `…PhotosorVideos`, `…OtherUserContent`.

## Außerdem anpassen

- `AppStore/beschreibung.txt` und `pruefer-hinweise.txt`: iCloud durch Konto
  ersetzen; die Prüfer brauchen einen Weg zur Anmeldung.
- Der Text im Umstellungs-Assistenten verweist auf die Datenschutzseite: erst
  veröffentlichen, dann freischalten.
