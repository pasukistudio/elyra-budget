# Pro-Status auf dem Server prüfen (Entwurf)

Stand 03.12.2026, nachgeführt am 08.12.2026.

**Schritt 1 (Datenbank, Schattenphase)** ist seit dem 08.12.2026 in Produktion
ausgeführt (`enforce = false`, keine Zugriffsregel geändert), die 28 Prüffälle
waren dort erfüllt. **Schritt 2 (Edge Functions)** liegt seit dem 08.12.2026
vor, noch nicht ausgeführt und nicht veröffentlicht. Bei Apple ist nichts
eingerichtet.

| Datei | Inhalt |
|---|---|
| `pro-pruefung.sql` | Tabellen, "Pro bis", `household_sharing` mit Neuberechnung bei Ereignissen und jede Nacht, `sharing_status`, Tester-Liste. Keine Regeländerung, `enforce = false`. Wiederholbar. **Ausgeführt.** |
| `check-pro-pruefung.sql` | 28 Prüffälle, bricht absichtlich ab |
| `pro-pruefung-kaeufe.sql` | Schritt 2: Schreibfunktionen für die Edge Functions, nur für `service_role`; drei Spalten mehr. Wiederholbar. |
| `check-pro-pruefung-kaeufe.sql` | 30 Prüffälle zu Schritt 2, bricht absichtlich ab |
| `pro-pruefung-fristen.sql` | Nächtliches Löschen alter Käufe und Meldungen. Wiederholbar. **Noch nicht ausgeführt.** |
| `check-pro-pruefung-fristen.sql` | 12 Prüffälle zu den Löschfristen, bricht absichtlich ab |
| `pro-pruefung-einrichtung.md` | Einrichtung von Schritt 2 in Supabase und App Store Connect |
| `../functions/link-purchase`, `../functions/apple-notifications`, `../functions/_shared` | Die beiden Edge Functions; Tests in `../functions/_tests` |
| `pro-pruefung-scharf.sql` | **Noch nicht ausführen.** Regeln, Einladungsregel, Zählerstand in der Pause, Rückweg |
| `check-pro-pruefung-scharf.sql` | 14 Prüffälle für die Scharfschaltung, erst nach deren Teil A sinnvoll |

Was beim Bauen vom Entwurf abweicht oder dazukam, steht unten unter
"Nachgeführt am 08.12.2026" (Schritt 1) und "Schritt 2 gebaut"; die
Abschnitte dazwischen sind an diesen Stellen angepasst.

Ziel: Die Regel aus `PRO-KONZEPT.md` wirksam machen, nämlich "7 Tage Kulanz,
dann pausiert das Teilen; jedes Mitglied darf zahlen; nichts wird gelöscht".
Heute kennt nur die App den Kaufstatus (StoreKit). `SharingAccess` rechnet die
Regel schon, bekommt aber kein Datum vom Server.

## Empfehlung in Kürze

1. **Kaufstatus kommt auf zwei Wegen zum Server, beide mit von Apple signierten
   Daten (JWS):**
   - **Verknüpfen:** Die App schickt nach Kauf, Wiederherstellen, Anmeldung und
     beim Start die signierte Transaktion an die Edge Function `link-purchase`.
     Sie verknüpft den Kauf (`originalTransactionId`) mit dem Konto.
   - **Aktuell halten:** Apple meldet Verlängerung, Ablauf, Rückerstattung und
     Widerruf per **App Store Server Notifications V2** an die Edge Function
     `apple-notifications`.
2. **Zur Absicherung später** (vor dem Scharfschalten): ein nächtlicher Abgleich
   mit der **App Store Server API** für Käufe, die bald ablaufen oder gerade
   abgelaufen sind. Er fängt verpasste Meldungen ab.
3. **Durchgesetzt wird in der Datenbank**, nicht in der App: Eine Tabelle
   `private.household_sharing` speichert je geteiltem Bereich, bis wann er offen
   ist (`open_until`). Die Zugriffsregeln (RLS) der sieben Datentabellen
   (Stand 08.12.: `monthly_allocations`, `budgets`, `fixed_costs`,
   `savings_goals`, `savings_contributions`, `transactions`,
   `installment_plans`) prüfen das. Kein Dauerauftrag nötig, weil ein absolutes Datum gespeichert wird.
4. **Erst beobachten, dann sperren:** Phase "Schatten" (Status wird berechnet und
   angezeigt, aber nichts gesperrt), danach ein Schalter in der Datenbank.
5. Pause sperrt nur das Abgleichen mit **anderen Personen**; Daten bleiben
   überall erhalten, der Besitzer gleicht seine eigenen Geräte weiter ab
   (Entscheidung 1).
6. **Neue Einladungen** setzen eigenes Pro des Besitzers voraus, und das prüft
   auch der Server. Ein bestehender Bereich läuft weiter, solange irgendein
   Mitglied zahlt (Entscheidung 6).

Die Entscheidungen von Pascal vom 03.12.2026 stehen am Ende und sind überall
eingearbeitet.

Aufwand grob 9 bis 10 Arbeitstage, siehe unten. Größtes Risiko: ein zahlendes
Mitglied wird fälschlich gesperrt. Dagegen helfen Schattenphase, Kulanzfrist,
Abgleich mit Apple, Warnhinweise und ein Notschalter.

## Warum nicht nur eines der drei Wege

| Weg | Gut | Schlecht |
|---|---|---|
| Signierte Transaktion (JWS) von der App | Sofort nach dem Kauf, keine Schlüssel nötig (Prüfung über Apples Zertifikatskette), verknüpft Kauf und Konto | Meldet nur, wenn die App läuft. Läuft ein Abo aus, während niemand die App öffnet, erfährt der Server nichts. |
| Benachrichtigungen V2 | Auch bei geschlossener App, kostenlos, kein Schlüssel nötig (Prüfung per Zertifikatskette) | Apple liefert nur ab, wenn der Server erreichbar ist (Apple wiederholt eine Zeit lang). Ordnet nur über `originalTransactionId` zu, kennt also das Konto erst nach dem Verknüpfen oder über `appAccountToken`. |
| Server API (Abfragen bei Apple) | Maßgeblicher Stand, heilt Lücken | Braucht einen Schlüssel (`.p8`), muss selbst anfragen, mehr Aufwand |

Darum: JWS zum Verknüpfen und für Sofort-Updates, Benachrichtigungen für den
laufenden Betrieb, Server API als Netz unter dem Seil.

Die JWS-Prüfung verlangt keinen geheimen Schlüssel: Die Signatur wird gegen die
mitgelieferte Zertifikatskette geprüft, die Kette gegen Apples öffentliches
Root-Zertifikat. Verwendet wird Apples eigene Bibliothek
`@apple/app-store-server-library` (in Deno per `npm:`; Entscheidung 10), statt
die Prüfung selbst zu schreiben wie bei `revoke-apple`. Das Wurzelzertifikat
(öffentlich, Apple Root CA - G3) liegt in `functions/_shared/apple-root.ts`.

## Verknüpfung Kauf und Konto

- Bei neuen Käufen setzt die App `appAccountToken` = Supabase-Nutzer-ID. Das
  steht dann in jeder Meldung und ordnet sie dem Konto zu, **aber nur, solange
  der Kauf noch mit keinem Konto verknüpft ist** (siehe "Schritt 2 gebaut").
  Was die App über `link-purchase` verknüpft, hat immer Vorrang.
- Bestehende Käufe (viele Nutzer haben Pro schon, oft ohne Konto) haben kein
  Token. Hier verknüpft `link-purchase` über die von der App geschickte
  `originalTransactionId`. Der Nutzer muss nichts tun, nur angemeldet sein.
- Ein Kauf gehört zu **einem** Konto. Meldet sich dieselbe Apple-ID unter einem
  zweiten Konto an und verknüpft dort, wird neu verknüpft: **der letzte gewinnt**
  (Entscheidung 5), der Zeitpunkt wird in `linked_at` festgehalten. Das erste
  Konto verliert damit das Pro dieses Kaufs und sein "Pro bis" sinkt entsprechend.
- Wer Pro ohne Konto nutzt, braucht nichts davon; die App prüft wie bisher
  lokal. Der Server ist nur für Teilen wichtig.

## Tabellen

Ursprünglicher Entwurf; die gebaute Fassung in `pro-pruefung.sql` weicht in
Kleinigkeiten ab (siehe "Nachgeführt am 08.12.2026"): `grace` statt
`grace_days`, Tabelle `pro_testers`, zusätzliche Spalten.

```sql
-- Ein Eintrag je Kauf (Abo oder Lifetime), unabhängig vom Konto.
create table private.pro_purchases (
    original_transaction_id text primary key,
    store text not null default 'apple' check (store in ('apple', 'google')),
    environment text not null check (environment in ('Production', 'Sandbox')),
    product_id text not null,
    kind text not null check (kind in ('subscription', 'lifetime')),
    user_id uuid references auth.users(id) on delete set null,
    linked_at timestamptz,
    expires_at timestamptz,           -- null bei Lifetime
    grace_expires_at timestamptz,     -- Apples Zahlungs-Kulanz (Billing Grace)
    is_trial boolean not null default false,
    auto_renew boolean,
    revoked_at timestamptz,           -- Rückerstattung oder Widerruf
    ownership text not null default 'PURCHASED',  -- oder FAMILY_SHARED
    last_signed_at timestamptz not null,          -- Stand der letzten Meldung
    updated_at timestamptz not null default now()
);
create index on private.pro_purchases (user_id);

-- Schon verarbeitete Meldungen (Apple wiederholt, Reihenfolge nicht garantiert).
create table private.apple_notifications (
    notification_uuid uuid primary key,
    original_transaction_id text,
    type text not null,
    subtype text,
    signed_at timestamptz not null,
    received_at timestamptz not null default now()
);

-- Ausnahmen von Hand (Support, Kulanz, Tester).
create table private.pro_overrides (
    user_id uuid primary key references auth.users(id) on delete cascade,
    pro_until timestamptz not null,   -- 'infinity' erlaubt
    note text not null default ''
);

-- Einstellungen, Schalter.
create table private.pro_config (
    id boolean primary key default true check (id),
    enforce boolean not null default false,       -- Notschalter: false = nie sperren
    enforced_since timestamptz,
    grace_days integer not null default 7
);
```

Alle ohne RLS-Regeln für Clients (Zugriff nur über Funktionen mit
`security definer`), wie `household_counters`.

Aus einem Kauf wird "Pro bis":

```
pro_until(Kauf) =
    revoked_at gesetzt            -> revoked_at   (also in der Vergangenheit)
    kind = lifetime               -> 'infinity'
    sonst                         -> greatest(expires_at, grace_expires_at)
pro_until(Nutzer) = max über seine Käufe (nur Production, außer Tester) und pro_overrides
```

- **Testphase** ist ein normaler Abo-Zeitraum (`is_trial`); sie zählt als Pro.
  Wer die Testphase abbricht, hat Pro bis zum Ende des Zeitraums, danach läuft
  die Kulanz.
- **Lifetime** ist ein einmaliger Kauf ohne Ablauf; Apple meldet ihn als
  `ONE_TIME_CHARGE`, bei Rückerstattung `REFUND`. Wer ihn schon hat, behält
  alles, sobald er verknüpft ist.
- **Familienfreigabe:** Für Abos in App Store Connect nur einschaltbar, wenn man
  das will, und danach nicht mehr abschaltbar. **Bleibt aus** (Entscheidung 4).
  Zur Sicherheit zählt auf dem Server nur `ownership = PURCHASED`.
- **Google später:** Die Spalte `store` ist dafür da. Play-Meldungen (RTDN)
  bekommen eine eigene Funktion; der Rest bleibt gleich.

## Von "Pro ist aus" zu "Teilen pausiert"

```sql
-- Je Haushalt: geteilt? und bis wann offen?
create table private.household_sharing (
    household_id uuid primary key references public.households(id) on delete cascade,
    shared boolean not null default false,   -- mehr als ein Mitglied
    shared_since timestamptz,
    open_until timestamptz                   -- null = nie gesperrt
);
```

`open_until` = **spätestens "Pro bis" aller Mitglieder** (`max`), plus
`grace_days`, mit Untergrenze `enforced_since + grace_days`. Zwei Folgen:

- Jedes Mitglied kann zahlen: Jeder Kauf eines Mitglieds hebt `max` an.
- Beim Scharfschalten hat **jeder geteilte Bereich mindestens 7 Tage Kulanz**
  ab `enforced_since` (Entscheidung 3), auch wenn Pro schon lange ausgelaufen ist
  oder nie verknüpft wurde. Danach gilt die normale Regel: 7 Tage nach Ablauf
  von Pro, dann Pause, bis irgendein Mitglied zahlt. Für Bereiche ohne jedes Pro
  zählt die Frist ab `greatest(shared_since, enforced_since)`.

Neu berechnet wird **bei Ereignissen**, nicht nach der Uhr:

- Kauf wird verknüpft oder durch eine Meldung geändert (`pro_purchases`).
- Mitglied tritt bei oder geht (`household_members`), Konto wird gelöscht, ein
  Kauf wird einem anderen Konto zugeordnet.
- Zur Sicherheit einmal nachts über `pg_cron` (gibt es im Projekt schon für
  `purge-deleted`).

Weil `open_until` ein absolutes Datum ist, läuft die Sperre von selbst ab, auch
wenn der Auftrag einmal ausfällt.

### Wirkung in den Regeln

```sql
create function private.sharing_open(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select coalesce(
        (select not s.shared or s.open_until is null or s.open_until > now()
                or not (select enforce from private.pro_config)
                or private.is_owner(target)          -- Entscheidung 1
         from private.household_sharing s where s.household_id = target),
        true);
$$;
```

Die Richtlinie `members only` der sieben Datentabellen (`monthly_allocations`,
`budgets`, `fixed_costs`, `savings_goals`, `savings_contributions`,
`transactions`, `installment_plans`) wird um
`and private.sharing_open(household_id)` ergänzt, für Lesen und Schreiben. Für
`households`, `household_members`, `profiles` und `user_area_prefs` (Wahl je
Person, nicht geteilt) bleibt alles wie bisher, damit Mitglieder ihren Bereich,
die Mitgliederliste und den Pausen-Hinweis sehen und den Bereich verlassen
können. Für Belege (`storage.objects`) gilt dieselbe Prüfung beim Ablegen
("members add receipts"), Ersetzen ("members replace receipts") und Entfernen
("members or leavers remove receipts", seit `delete-account.sql`), aber nur als
Folge der Pause eines geteilten Bereichs. Lesen ("members or leavers read
receipts") bleibt offen, siehe offene Punkte.

Dazu `household_seq` (neu, siehe "Nachgeführt"): In der Pause lehnt sie für
Mitglieder mit `42501` ab, damit die App den Zählerstand nicht als erledigt
merkt und die Änderungen des Besitzers aus der Pause später nachlädt.
Ob jemand für Belege **ohne Teilen** Pro hat, erzwingt der Server vorerst nicht;
das sperrt weiter nur die App (Entscheidung 7, später prüfen).

**Neue Einladungen:** Die Richtlinie `owners manage invitations` verlangt beim
Anlegen zusätzlich, dass der Besitzer selbst Pro hat (`private.may_invite()`:
Schalter aus oder `pro_until(auth.uid()) > now()`). Bestehende
Einladungen und Mitglieder bleiben davon unberührt; wer nicht zahlt, lädt nicht
neu ein, der Bereich bleibt aber offen, solange irgendein Mitglied zahlt
(Entscheidung 6). Das gilt erst mit `enforce = true`.

Was Pause **nicht** tut:

- Kein Löschen, auch nicht auf dem Server. Alles bleibt, wie es war.
- Kein Eingriff in Bereiche mit nur einem Mitglied. Eigene Geräte gleichen frei
  ab (`shared = false`).
- Der **Besitzer** gleicht seine eigenen Geräte weiter ab (Entscheidung 1). Andere
  Mitglieder können lokal weiterarbeiten, aber nicht hoch- oder herunterladen.
  Ihre Änderungen bleiben auf dem Gerät und werden beim Wiederaufleben des Pro
  durch den bestehenden Abgleich zusammengeführt (Hochladen ist je Datensatz ein
  `upsert` mit Fingerabdruck; was nicht hochgeladen wurde, wird später
  hochgeladen). Das passt zu "mit Pro läuft der Abgleich weiter und führt
  zusammen". Der Besitzer lädt weiter hoch und herunter, bekommt aber in der
  Pause keine Änderungen der anderen und sieht seine eigenen als einziger.

## App-Änderungen

- **Kauf:** `product.purchase(options: [.appAccountToken(userID)])`, wenn
  angemeldet. Danach und bei jedem Start/Wiederherstellen: `link-purchase` mit
  den JWS der aktuellen Einträge (`currentEntitlements`, `jwsRepresentation`).
  Fehler dabei sind still und werden beim nächsten Start wiederholt; der Kauf
  selbst darf nie daran scheitern.
- **Status:** neue Funktion `sharing_status(household)` liefert
  `state` (`active|grace|paused`), `shared`, `enforced` (ob die Sperre
  überhaupt scharf ist), `can_sync` (ob der Aufrufer gerade abgleichen darf,
  der Besitzer immer), `open_until`, `days_left`, `pro_until` (spätestes aller
  Mitglieder) und `my_pro_until` (eigenes, für Einladen). Für Nicht-Mitglieder
  keine Zeile. `SharingAccess` bleibt für Vorschau und
  Test, die Anzeige nimmt den Serverwert. Lifetime kommt als `infinity` an und
  wird zu `.distantFuture`.
- **Hinweise für alle Mitglieder** (nicht nur den Besitzer), damit jeder zahlen
  kann. Nur als Hinweis in der App, vorerst keine Mail und kein Push
  (Entscheidung 2): Beginn der Kulanz ("Pro ist abgelaufen, das Teilen pausiert in X Tagen"
  mit Kaufseite), nach 5 Tagen noch einmal, bei Pause ein ruhiger Hinweis in
  Bereich und Kontoseite ("Teilen pausiert. Deine Daten sind sicher."), beim
  Wiederaufleben ein kurzes "läuft wieder".
- **Abgleich:** Vor dem Abgleich eines geteilten Bereichs den Status prüfen.
  Pausierte Bereiche überspringen, ohne den Fehlerhinweis "Abgleich
  fehlgeschlagen" auszulösen. Sicherheitsnetz: Ein RLS-Fehler (`42501`) bei einem
  geteilten Bereich gilt als Pause, nicht als Fehler; das betrifft auch
  `household_seq`, die in der Pause mit `42501` ablehnt. Lesen liefert in der
  Pause keinen Fehler, nur keine Zeilen; deshalb darf die App den Zählerstand
  nur aus `household_seq` übernehmen, nie aus einer leeren Antwort ableiten. Der Fingerabdruck bleibt
  dabei unverändert, sodass später alles nachgeholt wird. Die bestehende
  Schutzregel gegen Massenlöschung greift beim Wiederaufleben nicht fälschlich,
  weil gelöschte Einträge nur markiert werden.
- **Einladen** bleibt Pro in der App; zusätzlich prüft der Server das in der
  Einladungsregel (Pro des Besitzers). Lehnt der Server ab, zeigt die App die
  Kaufseite statt eines Fehlers. Teilnehmen und Weiterarbeiten in bestehenden
  Bereichen hängt nicht daran.
- **Konto löschen:** `delete-account.sql` setzt `user_id` in `pro_purchases` auf
  `null` (passiert durch `on delete set null`), der Kauf bleibt erhalten und
  kann sich mit einem neuen Konto wieder verknüpfen.

## Einrichtung durch Pascal (selbst oder gemeinsam im Browser)

Nichts davon passiert ohne Absprache, Schlüssel tippe ich nicht ein.

**App Store Connect**

1. App > App-Informationen > **App Store Server Notifications**: Version 2
   wählen. Production-URL und Sandbox-URL:
   `https://kebnrmyeyirwlpepqgxu.supabase.co/functions/v1/apple-notifications`
   (für beide dieselbe, die Funktion unterscheidet an `environment`).
2. Nur für den nächtlichen Abgleich (Phase 2): Benutzer und Zugriff >
   Integrationen > **In-App-Kauf** > Schlüssel anlegen, `.p8` laden (geht nur
   einmal), **Key ID** und **Issuer ID** notieren. Ein eigener Schlüssel, nicht
   der von "Mit Apple anmelden".
3. Familienfreigabe bei den Abos prüfen (aus lassen).
4. Die numerische **Apple ID** der App: 6800257447 (laut App Store Connect
   und App-Store-Link), steht in `functions/_shared/apple-store.ts`.

**Supabase**

1. Migrationen aus diesem Entwurf ausführen (macht Pascal oder wir gemeinsam, wie
   bei den anderen Dateien in `supabase/design`).
2. Edge Functions `link-purchase` (mit Aufruferprüfung beim Auth-Server wie
   `revoke-apple`) und `apple-notifications` (**Verify JWT aus**, weil Apple
   keinen Token schickt; die Echtheit kommt aus der Signatur) anlegen.
3. Secrets: für Schritt 2 keine (Bundle-ID und Apple-ID stehen im Code, siehe
   "Schritt 2 gebaut"); später für den nächtlichen Abgleich `APPLE_IAP_KEY_ID`,
   `APPLE_IAP_ISSUER_ID`, `APPLE_IAP_PRIVATE_KEY`.

Schritt für Schritt: `pro-pruefung-einrichtung.md`.

Hinweis: Der kostenlose Tarif pausiert das Projekt nach einer Woche ohne
Zugriff. Dann kämen Apples Meldungen nicht an. Apple wiederholt, doch das ist ein
weiterer Grund, mit den ersten Abos auf Pro zu wechseln, wie schon beschlossen.

## Sandbox und TestFlight

- Käufe in TestFlight laufen in der **Sandbox**. Sandbox-Meldungen kommen an die
  Sandbox-URL; Zeit ist gerafft (ein Monat dauert 5 Minuten, ein Abo läuft nach
  ca. 6 Verlängerungen aus).
- Es gibt nur ein Supabase-Projekt. Darum zählen Sandbox-Käufe **nur für
  freigegebene Tester** (Liste in der Datenbank), sonst könnte jeder
  TestFlight-Kauf Teilen freischalten. In Production zählen nur
  `Production`-Käufe.
- 7 Tage Kulanz lassen sich nicht abwarten. `private.pro_config.grace` ist
  deshalb ein Zeitraum (nicht ganze Tage); beim Test auf wenige Minuten stellen
  (`update private.pro_config set grace = interval '5 minutes'`, danach wieder
  `interval '7 days'`; jede Änderung rechnet alle Bereiche neu). Außerdem eine
  SQL-Datei `check-pro-pruefung.sql` im Stil der anderen `check-*.sql` (läuft in
  einer Transaktion, speichert nichts) mit etwa diesen Fällen:
  Lifetime nie gesperrt; Abo aktiv; Abo abgelaufen, Tag 3 / Tag 8; Zahlung durch
  zweites Mitglied hebt auf; Rückerstattung; Besitzer allein nie gesperrt;
  Schalter aus sperrt nie; Sandbox ohne Tester zählt nicht; zweites Mitglied
  tritt bei, Frist ab Beitritt.
- Funktionstests ohne Apple: JWS-Prüfung mit selbst erzeugter Kette in Node, wie
  `apple.ts` heute getestet wurde.
- Echte Prüfung: Testkauf in TestFlight, Meldung erscheint in
  `apple_notifications`; "Testbenachrichtigung anfordern" (Server API, Phase 2);
  Sandbox-Abo bis Ablauf laufen lassen; Rückerstattung in der Sandbox ist nicht
  möglich und wird nur per SQL-Fall geprüft.
- Auch bei lokalen StoreKit-Dateien in Xcode kommt nichts an den Server; dort
  nur die App-Seite prüfen.
- **Nicht geprüft** werden kann vorab: das Verhalten von Apple in Production
  (Wiederholungen, Reihenfolge). Deshalb die Schattenphase mit echten Käufen.

## Risiken: fälschlich gesperrte Zahler

| Risiko | Gegenmittel |
|---|---|
| Meldung geht verloren, Ablaufdatum bleibt alt | App sendet bei jedem Start das aktuelle JWS; nächtlicher Abgleich mit Apple; 7 Tage Kulanz |
| Kauf nie verknüpft (vor dem Konto gekauft, App nie geöffnet) | Beim Scharfschalten mindestens 7 Tage ab `enforced_since`, Hinweis in der App, "Kauf wiederherstellen" verknüpft ebenfalls |
| Kauf mit Apple-ID A, Konto mit Anmeldung B (auch verstecktes Apple-Postfach) | Verknüpfung über die App, nicht über die E-Mail; letzter gewinnt; `pro_overrides` für Einzelfälle |
| Zahlungsproblem bei der Verlängerung | Apples Zahlungs-Kulanz (`grace_expires_at`) und Wiederholversuche zählen mit, erst dann beginnen die 7 Tage |
| Reihenfolge der Meldungen | `last_signed_at` und `notification_uuid`: ältere Meldungen überschreiben nichts |
| Supabase pausiert oder fällt aus | Apple wiederholt; der Notschalter `enforce = false` hebt alle Sperren sofort auf |
| Rückerstattung trifft nur ein Produkt | wie in der App: Pro, solange irgendein Kauf gilt |
| Fehler in den Regeln sperrt alle | Schattenphase, SQL-Prüffälle, Notschalter, Sperre betrifft nie Besitzer-Geräte und nie ungeteilte Bereiche |

Die Sperre betrifft nur das Abgleichen, nie Daten. Das begrenzt den Schaden eines
Fehlers auf "Teilen steht kurz still".

## Reihenfolge

1. **Datenbank (Schatten)**, 1,5 bis 2 Tage: Tabellen, `pro_until`,
   `household_sharing`, `sharing_status`, Ereignisse, SQL-Prüffälle, vorbereitete
   (noch nicht eingespielte) Regeln inklusive Einladungsregel. Noch keine
   RLS-Änderung. **Seit 08.12.2026 in Produktion ausgeführt.**
2. **Edge Functions**, 2 Tage: `apple-notifications`, `link-purchase`, Tests in
   Node. Dazu Einrichtung bei Apple/Supabase (Pascal). **Gebaut am 08.12.2026**
   (siehe "Schritt 2 gebaut"), noch nicht ausgeführt und nicht veröffentlicht;
   Einrichtung in `pro-pruefung-einrichtung.md`.
3. **App**, 2 bis 3 Tage: Token beim Kauf, Verknüpfen, Statusabfrage, Hinweise,
   Abgleich überspringt pausierte Bereiche. Als Teil einer normalen Version.
4. **Test in TestFlight/Sandbox**, 1 bis 2 Tage.
5. **Schattenphase**, etwa 2 Wochen mit echten Käufen: Prüfen, ob alle zahlenden
   Nutzer verknüpft sind und `pro_until` stimmt (Abgleich der Zahlen gegen App
   Store Connect). Keine Sperre.
6. **Nächtlicher Abgleich mit Apple** (Server API), etwa 1 Tag, vor dem nächsten
   Schritt.
7. **Scharfschalten**, erst mit Supabase Pro und den ersten Abos (Entscheidung
   9): `pro-pruefung-scharf.sql` Teil A (RLS-Änderung, Einladungsregel,
   `household_seq`; ändert allein noch nichts), `check-pro-pruefung-scharf.sql`,
   dann Teil B `enforce = true` (`enforced_since` setzt der Trigger). Mindestens eine App-Version mit den Hinweisen muss
   vorher breit verteilt sein.
8. Danach: Beleg-Upload-Prüfung auf Nutzerebene später prüfen (Entscheidung 7).
   Die Datenschutzerklärung wird ergänzt, bevor Schritt 7 kommt.

Zusammen etwa 9 bis 10 Arbeitstage (die Bibliothek spart Eigenbau, die
Einladungsregel kostet einen halben Tag), plus Wartezeit der Schattenphase.

## Datenschutz

Gespeichert werden Kennung des Kaufs, Produkt, Ablauf und Konto-Verknüpfung, keine
Zahlungsdaten. Gehört in die Datenschutzerklärung (zusammen mit dem Eintrag zu
den Namen in `profiles`), bevor es scharf wird.

## Nachgeführt am 08.12.2026 (Schritt 1 gebaut)

### Abweichungen vom Entwurf

- **`grace` statt `grace_days`:** ein Zeitraum (`interval`, Vorgabe 7 Tage),
  damit sich die Frist zum Testen auf Minuten stellen lässt, wie oben im
  Abschnitt Sandbox verlangt. Mit ganzen Tagen ging das nicht.
- **Tester-Liste** als eigene Tabelle `private.pro_testers (user_id, note)`.
  Sandbox-Käufe zählen nur für Konten darin. Eintragen von Hand im Dashboard.
- **`household_sharing`** hat zusätzlich `pro_until` (spätestes "Pro bis" der
  Mitglieder, für `sharing_status` und die Auswertung der Schattenphase) und
  `refreshed_at`.
- **`shared_since`** wird nicht fortgeschrieben, sondern jedes Mal neu
  bestimmt: der Beitritt (`household_members.created_at`) des zweitältesten
  heutigen Mitglieds. So kommt der nächtliche Lauf immer zum selben Ergebnis.
  Geht das zweite Mitglied und kommt später ein anderes, zählt dessen Beitritt.
- **Untergrenze in der Schattenphase:** Solange `enforced_since` leer ist,
  zählt nur `shared_since + grace`. Die Schattenphase zeigt also, was ohne
  Übergangsfrist gelten würde; beim Scharfschalten hebt `enforced_since` jeden
  geteilten Bereich auf mindestens 7 Tage (Entscheidung 3).
- **`enforced_since`** setzt ein Trigger beim ersten `enforce = true`. Wird der
  Notschalter gezogen und später wieder eingeschaltet, bleibt das erste Datum
  (keine zweite Übergangsfrist). Soll es eine geben: `enforced_since` vor dem
  Einschalten von Hand auf `null` setzen.
- **Einladungsregel** ruft `private.may_invite()` statt
  `private.has_pro(auth.uid())`. `may_invite` prüft den Schalter selbst, so
  ändert die neue Regel nichts, solange `enforce = false`. `has_pro(uuid)`
  bleibt für Clients gesperrt, sonst ließe sich das Pro anderer abfragen.
- **`apple_notifications`** hat zusätzlich `environment`.
- **`pro_overrides`** heben Pro nur an: Eine Ausnahme mit Datum in der
  Vergangenheit senkt einen Kauf nicht.
- **Trigger fangen Fehler ab:** Schlägt die Neuberechnung fehl, gibt es nur eine
  Warnung im Log; Beitreten, Verlassen, Bereich anlegen, Konto und Bereich
  löschen gehen durch. Der nächtliche Lauf (3:29 Uhr UTC, pg_cron
  `refresh-household-sharing`) holt es nach. Im Zweifel ist ein Bereich offen:
  fehlt seine Zeile in `household_sharing`, liefert `sharing_open` true.

### Neu gefunden

- **Zählerstand in der Pause:** Lesen liefert für ein pausiertes Mitglied
  keinen Fehler, nur keine Zeilen; `household_seq` lieferte weiter den
  aktuellen Zählerstand, weil der Besitzer abgleicht. Die Apps (iOS und
  Android, auch alle veröffentlichten) merken sich diesen Stand nach dem
  Herunterladen und hätten die Änderungen des Besitzers aus der Pause nach dem
  Wiederaufleben nie geholt. Deshalb ersetzt `pro-pruefung-scharf.sql`
  `household_seq`: In der Pause lehnt sie für Mitglieder mit `42501` ab. Ältere
  Apps melden den Bereich dann als Problem ("Abgleich fehlgeschlagen" für diesen
  einen Bereich, die anderen laufen weiter, Fehler sind je Bereich getrennt),
  verlieren aber nichts.
- **Belege entfernen:** Seit `delete-account.sql` heißen die Speicher-Regeln
  "members or leavers read/remove receipts". Entfernen wird in der Pause mit
  gesperrt, sonst könnte ein pausiertes Mitglied Belege im Bereich löschen. Wer
  einen Bereich gerade gelöscht hat (Merkzettel in
  `pending_receipt_deletions`), ist nicht betroffen: Für einen entfernten
  Bereich gibt es keine Zeile, `sharing_open` ist dann true.
- **`installment_plans`** (seit 08.12.2026) ist die siebte Datentabelle und
  bekommt dieselbe Regel. `user_area_prefs` ist je Person und bleibt frei.

### Wechselwirkungen, geprüft

| Vorgang | Wirkung | Prüffall |
|---|---|---|
| Bereich anlegen | Besitzer wird per Trigger Mitglied, Zeile mit `shared = false` | 1, 13 |
| Einladung annehmen (`accept_invitation`) | Neuberechnung, Frist ab Beitritt | 1, 25 |
| Verlassen, entfernt werden | Neuberechnung, bei einem Mitglied nicht mehr geteilt | 27 |
| Konto löschen (`delete_account`) | Mitgliedschaften gehen, Käufe bleiben mit `user_id = null`, Ausnahme und Tester-Eintrag gehen mit | 28 |
| Bereich löschen (`delete_household`, `delete_household_noted`) | Zeile in `household_sharing` geht per Kaskade, kein Fehler | 28 |
| Besitzerwechsel (`transfer_household`, beim Konto-Löschen) | `open_until` ändert sich nicht; die Ausnahme für den Besitzer gilt sofort für den neuen | (Regel liest die Rolle live) |
| `purge-deleted`, `purge-unconfirmed` | keine; nie bestätigte Konten haben keine Mitgliedschaft | — |
| `revive-deleted`, `stamp_change` | keine; `household_sharing` hat keinen Änderungszähler | — |
| Kauf einem anderen Konto zuordnen | beide Seiten neu berechnet | 24 |
| `pro_config` ändern | alle Bereiche neu berechnet | 10, 26 |

### Getestet

Am 08.12.2026 lokal mit PGlite 0.6.3 (Postgres 19 in Node, ohne Supabase) und
nachgebauten Teilen von Supabase (`auth.users`, `auth.uid()`, Rollen,
`storage.objects`, `cron.schedule`). Dort liefen alle bestehenden Dateien in
der Reihenfolge ihrer Einführung, danach `pro-pruefung.sql` zweimal: 28 von 28
Fällen, Scharfschaltung Teil A zweimal und Rückweg: 14 von 14, alle anderen
`check-*.sql` danach unverändert erfüllt. Gegen die echte Datenbank ist nichts
gelaufen. Abweichungen der echten Umgebung (Rechte-Voreinstellungen von
Supabase im Schema `private`, `pg_cron`) zeigt erst der erste Lauf dort.

### Auswertung der Schattenphase (Vorschlag)

```sql
-- Geteilte Bereiche und ihr Stand; ohne Namen der Personen.
select s.household_id, s.shared_since, s.pro_until, s.open_until,
       case when s.pro_until > now() then 'active'
            when s.open_until > now() then 'grace' else 'paused' end as state
from private.household_sharing s where s.shared order by s.open_until;

-- Käufe je Umgebung und ob verknüpft.
select environment, kind, user_id is not null as linked, count(*)
from private.pro_purchases group by 1, 2, 3 order by 1, 2, 3;
```

### Offen, vom Eigentümer zu entscheiden

1. **Anzeige in der Schattenphase:** `sharing_status` liefert `state` schon
   jetzt, auch `paused`, mit `enforced = false`. Vorschlag: Die App zeigt
   Hinweise erst bei `enforced = true` (sonst sähen Nutzer mit noch nicht
   verknüpftem Kauf "pausiert"); in der Schattenphase nur intern auswerten.
2. **Belege lesen in der Pause:** Der Entwurf sperrt nur das Hochladen. Gebaut:
   Ablegen, Ersetzen, Entfernen gesperrt, Lesen offen. Ein pausiertes Mitglied
   kann also Belege laden, deren Pfad es schon kennt.
3. **Bereichsdaten in der Pause:** `households` bleibt laut Entwurf offen. Ein
   pausiertes Mitglied kann damit weiter Name, Symbol, Standardbudget,
   Ampelgrenzen und Aufrunden des Bereichs ändern. Wenn das nicht gewollt ist:
   Ändern für Nicht-Besitzer in der Pause sperren, Lesen offen lassen
   (wäre eine Ergänzung in `pro-pruefung-scharf.sql`).
4. **Android-Käufe:** Wie im Issue vermerkt zählen Google-Käufe noch nicht. Ein
   Haushalt, in dem nur ein Android-Mitglied zahlt, würde pausieren. Vor dem
   Scharfschalten klären (Play-Meldungen oder `pro_overrides`).
5. **Zweite Übergangsfrist** nach dem Notschalter: heute keine (siehe oben).
6. **Wer schreibt Käufe:** gelöst mit Schritt 2 (`pro-pruefung-kaeufe.sql`).

## Schritt 2 gebaut (08.12.2026)

Dateien: `functions/link-purchase`, `functions/apple-notifications`,
gemeinsam `functions/_shared` (Prüfung, Wurzelzertifikat, Datenbank),
`pro-pruefung-kaeufe.sql` mit `check-pro-pruefung-kaeufe.sql`, Tests in
`functions/_tests`, Einrichtung in `pro-pruefung-einrichtung.md`.

### Ablauf

**`link-purchase`** (Aufruf durch die App, Schritt 3):

- `POST {"transactions": ["<jwsRepresentation>", …]}` mit dem Token des
  angemeldeten Kontos; höchstens 10 Einträge zu je höchstens 16 000 Zeichen.
- Wer anfragt, fragt die Funktion beim Auth-Server nach (wie `revoke-apple`);
  ohne gültige Anmeldung 401, anonyme Konten 403.
- Antwort `200 {"results": [...]}` je Eintrag in derselben Reihenfolge:
  `linked`, `updated`, `unchanged`, `stale`, `conflict`, `ignored` (kein
  Pro-Produkt), `invalid` (Prüfung gescheitert). Sonst 400 (falsche Form), 413
  (zu groß), 500 (Datenbank), 503 (Auth-Server nicht erreichbar). Alles ist
  wiederholbar; die App wiederholt Fehler still beim nächsten Start.

**`apple-notifications`** (Apple, App Store Server Notifications V2):

- `POST {"signedPayload": "…"}`, höchstens 64 000 Zeichen. Geprüft werden die
  Meldung und die darin signierte Transaktion und Verlängerungsinfo, jede für
  sich.
- 200: verarbeitet, schon bekannt oder nicht für Pro (etwa `TEST`, fremdes
  Produkt). 400: keine gültige Meldung für diese App. 500: Datenbank, 503:
  Sperrlisten-Abfrage bei Apple gescheitert; in beiden Fällen schickt Apple
  die Meldung später noch einmal.
- Alles in einer Datenbank-Transaktion: Scheitert das Speichern, bleibt auch
  `notification_uuid` ungespeichert, damit die Wiederholung wirkt.

### Was geprüft wird

| Prüfung | Wo |
|---|---|
| Signatur, Kette bis **Apple Root CA - G3** (nur diese Wurzel, die mitgeschickte wird nicht benutzt), Apples Kennzeichen (OIDs) im Zwischen- und Blattzertifikat | Bibliothek |
| Bundle-ID `de.pasukistudio.elyrabudget` (nur die Store-App) | Bibliothek, für Meldung und Transaktion |
| Apple-ID der App 6800257447 | Bibliothek in Production; in der Sandbox die Funktion, wenn die Meldung eine mitbringt |
| Umgebung nur `Production` oder `Sandbox`; `Xcode` und `LocalTesting` (nicht von Apple signiert) werden abgelehnt. Je Umgebung ein eigener Prüfer, die Transaktion muss zur Umgebung der Meldung passen | Funktion und Bibliothek |
| Produkt: nur `…pro.monthly`, `…pro.yearly` (Typ Abo), `…pro.lifetime.v1` (Typ einmalig); anderes wird nicht gespeichert | Funktion |
| Form: Kennungen nur Ziffern, Zeiten plausibel, Abo mit Ablaufdatum | Funktion und Datenbank |
| Zertifikate gelten | `apple-notifications` gegen die aktuelle Zeit, `link-purchase` gegen das Signaturdatum. Keine Sperrliste (OCSP): Die Bibliothek braucht dafür Funktionen von node:crypto, die im Deno des Servers fehlen (Stand 10.12.2026) |

`link-purchase` prüft die Kette zum Zeitpunkt der Signatur und ohne
Sperrliste: Die App schickt Käufe, die StoreKit auf dem Gerät gespeichert hat;
deren Signatur kann älter sein als die Laufzeit von Apples Signierzertifikat,
und ein zahlender Nutzer soll daran nicht scheitern. Fälschen lässt sich damit
nichts, es fehlt nur der Abgleich mit Apples Sperrliste.

### Reihenfolge und Wiederholungen

- **Dieselbe Meldung** (`notification_uuid`) wirkt nur einmal; eine
  Wiederholung bekommt 200.
- **Welcher Stand gilt** (Abweichung vom Entwurf, dort nur `last_signed_at`):
  zuerst das Kaufdatum der Transaktion (`purchased_at`, neue Spalte), dann
  das Signaturdatum. Jede Abo-Verlängerung ist eine eigene Transaktion; eine
  ältere, aber frisch signierte (etwa aus dem Verlauf eines Geräts) setzt den
  Ablauf so nie zurück. Rückerstattung und deren Rücknahme betreffen dieselbe
  Transaktion und entscheiden sich am Signaturdatum.
- **Verlängerungsinfo** (verlängert sich, Apples Zahlungs-Kulanz) kommt nur
  mit Meldungen und hat ihr eigenes Signaturdatum (`renewal_signed_at`, neue
  Spalte).
- **Widerruf bei Abo-Wechsel:** Wechselt jemand auf ein höheres Abo, widerruft
  Apple die alte Transaktion (`isUpgraded`). Das zählt nicht als Verlust.
- Eine Rückerstattung einer älteren Abo-Periode ändert nichts, solange eine
  jüngere Transaktion gilt.

### Verknüpfung und `appAccountToken`

- **Die App verknüpft** (`link-purchase`): immer mit dem anfragenden Konto,
  auch wenn der Kauf schon einem anderen gehört und auch mit einem älteren
  Stand (Entscheidung 5, der letzte gewinnt). Der Token im Kauf spielt dabei
  keine Rolle.
- **Apples Meldung** verknüpft über `appAccountToken` nur einen Kauf, der noch
  mit keinem Konto verknüpft ist, und nur, wenn es das Konto gibt. Sie nimmt
  nie einem Konto einen Kauf weg. Grund: Der Token stammt vom Kaufzeitpunkt;
  wer den Kauf danach in der App unter einem anderen Konto verknüpft hat, soll
  ihn nicht durch die nächste Verlängerungsmeldung verlieren.
- Konto gelöscht: Der Kauf bleibt ohne Konto (Schritt 1); ein Token, der auf das
  gelöschte Konto zeigt, verknüpft nichts mehr. Das nächste Verknüpfen aus der
  App holt ihn zurück.
- Sandbox-Käufe werden gespeichert und verknüpft, zählen aber nur für Tester
  (Schritt 1). Gleiche Kennung in anderer Umgebung, anderer Art oder mit
  Familienfreigabe ändert einen gespeicherten Kauf nie (`conflict`).

### Logs

Nur Art und Ergebnis (`apple-notifications: Production DID_RENEW: updated`,
`link-purchase: linked,ignored`) und Fehlergründe ohne Inhalt. Nie signierte
Daten, Kauf- oder Transaktionskennungen, Token, Konto-IDs oder die
Fehlermeldung der Datenbank (nur deren Code). Der Test prüft das.

### Abweichungen vom Entwurf

- **Keine Secrets `APPLE_APP_ID`, `APPLE_BUNDLE_ID`:** Bundle-ID, Apple-ID und
  Produkte stehen als Konstanten im Code. Sie sind öffentlich, und so kann sie
  niemand im Dashboard falsch setzen. Ändern heißt neu veröffentlichen.
- **Reihenfolge** über Kaufdatum und Signatur statt nur `last_signed_at`
  (siehe oben), dazu drei Spalten in `pro_purchases` und `outcome` in
  `apple_notifications`.
- **Schreibfunktionen im Schema `public`** (`pro_link_purchase`,
  `pro_apply_apple_notification`), weil die Edge Functions über die API
  schreiben und `private` dort nicht erreichbar ist. Ausführen darf sie nur
  `service_role`; die eigentliche Arbeit machen `private.store_apple_purchase`
  und `private.store_apple_renewal`, die niemand direkt aufrufen darf.
- **Zertifikatsprüfung** eigen in `_shared/apple-chain.ts` (WebCrypto statt `X509Certificate` der Bibliothek, das im Deno des Servers teils nicht umgesetzt ist). Ohne OCSP.
- **Wurzelzertifikat** aus dem Zertifikatsspeicher von macOS übernommen statt
  von apple.com geladen; byte-gleich mit der Kopie in Apples Bibliothek, der
  Fingerabdruck ist im Code vermerkt und wird im Test geprüft. Nachprüfen mit
  dem Befehl in `apple-root.ts`.
- **Test-App:** Ihre lokalen StoreKit-Käufe haben die Umgebung `Xcode` und
  werden abgelehnt (Entscheidung 8: Prüfung nur über Sandbox und TestFlight der
  Store-App).

### Missbrauchswege, die die Entscheidungen offen lassen

1. **Weitergereichter Kauf** (Entscheidung 5): Eine signierte Transaktion ist
   wie ein Inhaberpapier. Wer sie hat, kann sie unter seinem Konto verknüpfen
   und nimmt dem bisherigen Konto damit das Pro dieses Kaufs, bis dessen App
   beim nächsten Start wieder verknüpft (dann hin und her). Zu bekommen ist sie
   nur vom Gerät des Käufers, praktisch also nur, wenn er sie selbst
   herausgibt. Freischalten kann ein Kauf immer nur ein Konto zur Zeit.
   Möglich, falls gewollt: Neu-Verknüpfen ablehnen, wenn der Kauf einen Token
   eines anderen bestehenden Kontos trägt (trifft aber auch den gewollten
   Kontowechsel derselben Person), oder höchstens ein Wechsel je Tag.
2. **Pro verleihen** (Entscheidung 6): Ein Mitglied mit Pro hält jeden seiner
   Bereiche offen. Wer Lifetime hat, kann so beliebigen Bereichen beitreten
   und sie offen halten. Gewollt, solange "irgendein Mitglied zahlt" gilt.
3. **Fremder Token beim Kauf:** Eine veränderte App kann beim Kauf einen
   beliebigen `appAccountToken` setzen. Das verknüpft den eigenen, bezahlten
   Kauf mit einem fremden Konto, solange er sonst unverknüpft ist: ein
   Geschenk, kein Schaden; weggenommen wird dadurch nichts.
4. **Alte Daten wiederholen:** Ein alter, echter Kauf kann nichts zurücksetzen
   (Reihenfolge), nur verknüpfen (Punkt 1). Eine alte Meldung wirkt nur einmal.
5. **Last auf die Funktionen:** `apple-notifications` ist ohne Anmeldung
   erreichbar. Gefälschte Meldungen werden abgelehnt, bevor die Datenbank
   gefragt wird; mit einer kopierten echten Apple-Kette kostet eine Fälschung
   nur Rechenzeit für die Signaturprüfung.
   Jede kostet aber einen Aufruf (Kontingent des Supabase-Tarifs). `link-purchase` nur für angemeldete Konten, höchstens 10
   Prüfungen je Aufruf. Eine eigene Drosselung gibt es nicht.
6. **Sandbox:** TestFlight-Käufe kosten nichts. Sie werden gespeichert, zählen
   aber nur für Konten in `pro_testers`.

### Für die App (Schritt 3)

- Beim Kauf `appAccountToken` = Konto-ID (UUID), wenn angemeldet.
- Nach Kauf, Wiederherstellen, Anmeldung und beim Start: alle
  `Transaction.currentEntitlements` der Pro-Produkte als `jwsRepresentation` in
  einem Aufruf an `link-purchase`. Fehler still, beim nächsten Start
  wiederholen.
- Die Antwort braucht die App nicht auszuwerten; `invalid` deutet auf eine
  Test-App oder lokale StoreKit-Datei hin.

### Getestet

- **SQL** am 08.12.2026 lokal mit PGlite wie in Schritt 1: alle bestehenden
  Dateien, `pro-pruefung.sql`, dann `pro-pruefung-kaeufe.sql` zweimal:
  30 von 30 Fällen, `check-pro-pruefung.sql` davor und danach 28 von 28,
  Scharfschaltung Teil A danach 14 von 14. Gegenprobe: Mit absichtlich
  eingebauten Fehlern (Recht für `authenticated`, Reihenfolge abgeschaltet)
  schlagen 8 bzw. 6 Fälle an.
- **Edge Functions** mit Apples Bibliothek 3.1.0 und einer selbst erzeugten
  Kette (`_tests/chain.ts`), in Node 26 und Deno 2.9: 22 Tests, unter anderem
  fremde App und Apple-ID, Xcode-Umgebung, falsche Signatur, Kette ohne
  Apples Kennzeichen, fremde Wurzel, falsches Produkt, Größe, Anmeldung,
  Antworten für Apples Wiederholung, Gültigkeit der Zertifikate (Signaturdatum
  gegen jetzt), Fehlergründe im Log und dass die Logs nichts preisgeben.
  Die Kette im Test hat Apples Form (Namen mit C/O/OU/CN, P-384). Eigene
  Prüfung zusätzlich in Deno 2.1.4 geprüft, das wie der Server `X509Certificate`
  nur teilweise kann.
  `deno check` für beide Funktionen ohne Fehler.
- **Zusammenspiel** einmalig: Handler, Bibliothek und PGlite mit den
  SQL-Dateien (Parameternamen und Typen passen; verknüpfen, Meldung,
  Wiederholung, Rückerstattung, TEST, der letzte gewinnt).

**Nicht getestet:** die Laufzeit von Supabase (älteres Deno), die echte
Veröffentlichung, Apples echte Meldungen, echte
StoreKit-Daten der App, die Rechte-Voreinstellungen im echten Projekt.

### Offen, vom Eigentümer zu entscheiden

1. **Neu-Verknüpfen begrenzen?** (Missbrauchsweg 1) Heute gilt ohne
   Einschränkung "der letzte gewinnt".
2. **Aufbewahrung:** entschieden am 09.12.2026, feste Fristen
   (`pro-pruefung-fristen.sql`): Meldungen 12 Monate, Abos 12 Monate nach
   ihrem Ende, Einmalkäufe ohne Konto 12 Monate, erstattete Einmalkäufe 3
   Jahre. Ein Einmalkauf mit Konto bleibt, solange das Konto besteht.
3. **Wann die Production-URL eintragen:** Vorschlag zuerst Sandbox, nach einem
   erfolgreichen TestFlight-Kauf Production; beides vor der App-Version mit
   Schritt 3, damit Verlängerungen schon ankommen.
4. **Google-Käufe** zählen weiter nicht (unverändert, siehe oben).

## Schritt 3 gebaut: iOS-App (08.12.2026)

Noch in keiner veröffentlichten Version. Solange `enforced = false` ist, sieht
der Nutzer nichts davon.

- **Kauf** mit `appAccountToken`, wenn angemeldet. **Verknüpfen**
  (`PurchaseLinker`) nach Kauf, Wiederherstellen, Anmeldung, Start, Rückkehr in
  die App und Kauf-Updates; je Start nur einmal für dasselbe Konto und dieselben
  Käufe (Kauf und Wiederherstellen immer). Fehler still, beim nächsten Anlass
  erneut.
- **Status** (`SharingStatusStore`) höchstens stündlich, bei Kulanz oder Pause
  alle zehn Minuten, außerdem beim Öffnen der Konto- und Teilen-Seite.
  Hinweise: Übersicht (Beginn der Kulanz, noch einmal bei zwei Resttagen, "läuft
  wieder"), Bereichsseite, Teilen-Seite, Konto-Seite.
- **Abgleich:** Statt vor jedem Bereich den Status abzufragen, dient
  `household_seq` als Probe (vor dem Senden, nach Löschungen, nach dem
  Herunterladen, nach einem abgelehnten Beleg). Ein `42501` gilt nur dann als
  Pause, wenn `sharing_status` für den Bereich `can_sync = false` meldet, sonst
  bleibt es ein Fehler.
- **Einladen:** Bei Ablehnung und fehlendem Pro laut Server werden die Käufe
  gemeldet und es wird noch einmal versucht, dann kommt die Kaufseite.

### Vor dem Scharfschalten offen

1. **Android** braucht dasselbe: Pause statt Fehler, `household_seq` als Probe
   nach `markDeleted` (die Regel trifft dort still 0 Zeilen) und nach
   abgelehnten Belegen, Hinweise, Einladungsablehnung. Google-Käufe zählen noch
   nicht.
2. **Ältere iOS-Versionen** (bis 1.6.4) merken sich eine Löschung als gesendet,
   wenn ein pausiertes Mitglied in einem Lauf nur löscht: Der Server ändert
   nichts und meldet keinen Fehler. Der Eintrag bleibt bei den anderen erhalten
   und fehlt nur auf diesem Gerät.

## Entscheidungen (03.12.2026)

1. **Besitzer bei Pause:** Er gleicht seine eigenen Geräte weiter ab. Nur der
   Abgleich mit anderen Personen pausiert.
2. **Hinweise:** Nur in der App, vorerst keine Mail und kein Push.
3. **Scharfschalten:** Mindestens 7 Tage Kulanz für jeden geteilten Bereich.
   Danach die normale Regel: 7 Tage nach Ablauf von Pro, dann Pause, bis
   irgendein Mitglied zahlt.
4. **Familienfreigabe:** aus.
5. **Ein Kauf, mehrere Konten:** Der letzte gewinnt.
6. **Einladen:** Neue Einladungen setzen eigenes Pro des Besitzers voraus. Ein
   bestehender Bereich läuft weiter, solange irgendein Mitglied zahlt.
7. **Belege ohne Teilen:** vorerst kein Serverzwang, die App sperrt weiter selbst.
   Später prüfen.
8. **Test-App (`…elyrabudget.dev`) und ihre Produkte:** Geklärt am 03.12.2026
   in App Store Connect: Es gibt dort nur drei Apps (Elyra Budget, KeyMatch,
   Elyra Teams), keine Test-App. Produkte hängen bei Apple an einer App, die
   Test-App hat also keine eigenen. Eine zweite Benachrichtigungs-URL ist nicht
   nötig; Apple meldet nur für die Store-App. Die Test-App verknüpft Käufe nur
   selbst (lokale StoreKit-Testdatei in Xcode, nicht geprüft). Die Pro-Prüfung
   testen wir mit der Sandbox und TestFlight der Store-App.
9. **Reihenfolge:** Schattenphase jetzt, Scharfschalten erst mit Supabase Pro und
   den ersten Abos.
10. **Bibliothek:** Apples `app-store-server-library`, kein Eigenbau.
