-- Prüft pro-pruefung-kaeufe.sql mit erfundenen Nutzern, Käufen und Meldungen
-- und bricht absichtlich ab, damit nichts davon bleibt. Setzt pro-pruefung.sql
-- und pro-pruefung-kaeufe.sql voraus. Erwartet: "ERGEBNIS" mit 30-mal true.
-- Ändert den Schalter nicht; Käufe lösen die Neuberechnung der betroffenen
-- Bereiche aus (wird mit zurückgenommen).
--
-- Zeit: now() steht in einer Transaktion still. Kauf- und Signaturdaten sind
-- deshalb feste Abstände zu now().
do $$
declare
    buyer uuid := gen_random_uuid();     -- kauft und verknüpft
    other uuid := gen_random_uuid();     -- verknüpft denselben Kauf danach
    partner uuid := gen_random_uuid();   -- zweites Mitglied von "area"
    gone uuid := gen_random_uuid();      -- Konto gibt es nicht
    area uuid := gen_random_uuid();
    abo text := '9900000000000001';
    life text := '9900000000000002';
    sandbox text := '9900000000000003';
    unlinked text := '9900000000000004';
    t0 timestamptz := now() - interval '40 days';  -- erster Abo-Zeitraum
    t1 timestamptz := now() - interval '10 days';  -- Verlängerung
    p record;
    res text;
    ok boolean;
    r text := '';
begin
    insert into auth.users (id) values (buyer), (other), (partner);
    update private.pro_config set enforce = false, enforced_since = null,
                                  grace = interval '7 days';

    -- Ein geteilter Bereich von buyer und partner, partner kam vor 30 Tagen dazu.
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', buyer, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (area, 'Gemeinsam');
    insert into public.household_invitations (household_id, code_hash)
    values (area, encode(sha256(convert_to('pruefung-kaeufe', 'UTF8')), 'hex'));
    perform set_config('request.jwt.claims', json_build_object('sub', partner, 'role', 'authenticated')::text, true);
    perform public.accept_invitation('pruefung-kaeufe');
    perform set_config('role', 'postgres', true);
    update public.household_members set created_at = now() - interval '30 days'
    where household_id = area and user_id = partner;
    update public.household_members set created_at = now() - interval '40 days'
    where household_id = area and user_id = buyer;
    perform private.refresh_sharing(area);

    -- Nur service_role darf schreiben -----------------------------------------
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', buyer, 'role', 'authenticated')::text, true);
    begin
        perform public.pro_link_purchase(buyer, life, life, 'Production',
            'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
            now(), null, null, false, now());
        r := r || ' | 1 angemeldet nicht verknüpfbar=false';
    exception when insufficient_privilege then
        r := r || ' | 1 angemeldet nicht verknüpfbar=true';
    end;
    begin
        perform public.pro_apply_apple_notification(gen_random_uuid(), 'TEST', null, 'Production', now());
        r := r || ' | 2 angemeldet keine Meldung=false';
    exception when insufficient_privilege then
        r := r || ' | 2 angemeldet keine Meldung=true';
    end;
    begin
        perform private.store_apple_purchase(life, life, 'Production',
            'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
            now(), null, null, false, now(), buyer, null);
        r := r || ' | 3 angemeldet nicht direkt=false';
    exception when insufficient_privilege then
        r := r || ' | 3 angemeldet nicht direkt=true';
    end;
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    begin
        perform public.pro_link_purchase(buyer, life, life, 'Production',
            'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
            now(), null, null, false, now());
        r := r || ' | 4 ohne Anmeldung nicht verknüpfbar=false';
    exception when insufficient_privilege then
        r := r || ' | 4 ohne Anmeldung nicht verknüpfbar=true';
    end;
    begin
        perform public.pro_apply_apple_notification(gen_random_uuid(), 'TEST', null, 'Production', now());
        r := r || ' | 5 ohne Anmeldung keine Meldung=false';
    exception when insufficient_privilege then
        r := r || ' | 5 ohne Anmeldung keine Meldung=true';
    end;
    perform set_config('role', 'service_role', true);
    begin
        perform private.store_apple_purchase(life, life, 'Production',
            'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
            now(), null, null, false, now(), buyer, null);
        r := r || ' | 6 service_role nur über die zwei Funktionen=false';
    exception when insufficient_privilege then
        r := r || ' | 6 service_role nur über die zwei Funktionen=true';
    end;

    -- Verknüpfen (link-purchase) ---------------------------------------------
    res := public.pro_link_purchase(buyer, abo, '9900000000000101', 'Production',
        'de.pasukistudio.elyrabudget.pro.monthly', 'subscription', 'PURCHASED',
        t0, t0 + interval '1 month', null, true, t0 + interval '1 minute');
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 7 erster Kauf verknüpft=' ||
        coalesce(res = 'linked' and p.user_id = buyer and p.linked_at = now()
                 and p.is_trial and p.purchased_at = t0
                 and private.pro_until(buyer) = t0 + interval '1 month', false);

    perform set_config('role', 'service_role', true);
    res := public.pro_link_purchase(buyer, abo, '9900000000000101', 'Production',
        'de.pasukistudio.elyrabudget.pro.monthly', 'subscription', 'PURCHASED',
        t0, t0 + interval '1 month', null, true, t0 + interval '1 minute');
    r := r || ' | 8 gleicher Stand noch einmal=' || coalesce(res = 'unchanged', false);

    -- Verlängerung: neue Transaktion, später gekauft. Hebt den Bereich an.
    res := public.pro_link_purchase(buyer, abo, '9900000000000102', 'Production',
        'de.pasukistudio.elyrabudget.pro.yearly', 'subscription', 'PURCHASED',
        t1, t1 + interval '1 year', null, false, t1 + interval '1 minute');
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    select open_until = t1 + interval '1 year' + interval '7 days' into ok
    from private.household_sharing where household_id = area;
    r := r || ' | 9 Verlängerung mit Wechsel auf jährlich, Bereich offen=' ||
        coalesce(res = 'updated' and p.transaction_id = '9900000000000102'
                 and p.product_id = 'de.pasukistudio.elyrabudget.pro.yearly'
                 and p.expires_at = t1 + interval '1 year' and not p.is_trial and ok, false);

    -- Ältere Transaktion, aber neu signiert (etwa vom Gerät): setzt nichts zurück.
    perform set_config('role', 'service_role', true);
    res := public.pro_link_purchase(buyer, abo, '9900000000000101', 'Production',
        'de.pasukistudio.elyrabudget.pro.monthly', 'subscription', 'PURCHASED',
        t0, t0 + interval '1 month', null, true, now());
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 10 ältere Transaktion setzt Ablauf nicht zurück=' ||
        coalesce(res = 'stale' and p.expires_at = t1 + interval '1 year'
                 and p.transaction_id = '9900000000000102', false);

    -- Gleiche Transaktion, älter signiert: nichts.
    perform set_config('role', 'service_role', true);
    res := public.pro_link_purchase(buyer, abo, '9900000000000102', 'Production',
        'de.pasukistudio.elyrabudget.pro.yearly', 'subscription', 'PURCHASED',
        t1, t1 + interval '1 year', now() - interval '1 day', false, t1);
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 11 älter signiert ändert nichts=' ||
        coalesce(res = 'stale' and p.revoked_at is null, false);

    -- Der letzte gewinnt: other verknüpft denselben Kauf, buyer verliert ihn.
    perform set_config('role', 'service_role', true);
    res := public.pro_link_purchase(other, abo, '9900000000000101', 'Production',
        'de.pasukistudio.elyrabudget.pro.monthly', 'subscription', 'PURCHASED',
        t0, t0 + interval '1 month', null, true, t0);
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    select open_until = now() - interval '30 days' + interval '7 days' into ok
    from private.household_sharing where household_id = area;
    r := r || ' | 12 letzter gewinnt, auch mit älterem Stand, Bereich neu berechnet=' ||
        coalesce(res = 'linked' and p.user_id = other
                 and p.expires_at = t1 + interval '1 year'
                 and private.pro_until(buyer) is null
                 and private.pro_until(other) = t1 + interval '1 year' and ok, false);

    -- Zurück zu buyer (die App verknüpft beim nächsten Start wieder).
    perform set_config('role', 'service_role', true);
    res := public.pro_link_purchase(buyer, abo, '9900000000000102', 'Production',
        'de.pasukistudio.elyrabudget.pro.yearly', 'subscription', 'PURCHASED',
        t1, t1 + interval '1 year', null, false, t1 + interval '1 minute');
    r := r || ' | 13 zurück verknüpft=' || coalesce(res = 'linked', false);

    -- Umgebung, Art oder Eigentum passen nicht: nichts ändern.
    res := public.pro_link_purchase(other, abo, '9900000000000103', 'Sandbox',
        'de.pasukistudio.elyrabudget.pro.yearly', 'subscription', 'PURCHASED',
        now(), now() + interval '1 year', null, false, now());
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    ok := res = 'conflict' and p.user_id = buyer and p.environment = 'Production';
    perform set_config('role', 'service_role', true);
    res := public.pro_link_purchase(other, abo, '9900000000000103', 'Production',
        'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
        now(), null, null, false, now());
    ok := ok and res = 'conflict';
    res := public.pro_link_purchase(other, abo, '9900000000000103', 'Production',
        'de.pasukistudio.elyrabudget.pro.yearly', 'subscription', 'FAMILY_SHARED',
        now(), now() + interval '1 year', null, false, now());
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 14 Sandbox, Art und Familienfreigabe ändern keinen Kauf=' ||
        coalesce(ok and res = 'conflict' and p.user_id = buyer
                 and p.transaction_id = '9900000000000102', false);

    -- Konto gibt es nicht; ungültige Form.
    perform set_config('role', 'service_role', true);
    res := public.pro_link_purchase(gone, life, life, 'Production',
        'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
        now(), null, null, false, now());
    ok := res = 'no_account';
    begin
        perform public.pro_link_purchase(buyer, 'abc', life, 'Production',
            'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
            now(), null, null, false, now());
        ok := false;
    exception when invalid_parameter_value then
        null;
    end;
    begin
        perform public.pro_link_purchase(buyer, life, life, 'Xcode',
            'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
            now(), null, null, false, now());
        ok := false;
    exception when invalid_parameter_value then
        null;
    end;
    begin
        perform public.pro_link_purchase(buyer, life, life, 'Production',
            'de.pasukistudio.elyrabudget.pro.monthly', 'subscription', 'PURCHASED',
            now(), null, null, false, now());
        ok := false;
    exception when invalid_parameter_value then
        null;
    end;
    perform set_config('role', 'postgres', true);
    r := r || ' | 15 unbekanntes Konto und falsche Form abgelehnt=' ||
        coalesce(ok and not exists (select 1 from private.pro_purchases where original_transaction_id = life), false);

    -- Sandbox-Kauf: wird gespeichert, zählt aber nur für Tester.
    perform set_config('role', 'service_role', true);
    res := public.pro_link_purchase(other, sandbox, sandbox, 'Sandbox',
        'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
        now(), null, null, false, now());
    perform set_config('role', 'postgres', true);
    r := r || ' | 16 Sandbox gespeichert, zählt ohne Tester nicht=' ||
        coalesce(res = 'linked' and private.pro_until(other) is null, false);

    -- Meldungen (apple-notifications) ------------------------------------------
    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000001', 'REFUND', null, 'Production', now(),
        abo, '9900000000000102', 'de.pasukistudio.elyrabudget.pro.yearly', 'subscription',
        'PURCHASED', t1, t1 + interval '1 year', now() - interval '1 hour', false,
        now(), null, false, null, now());
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 17 Rückerstattung per Meldung=' ||
        coalesce(res = 'updated' and p.revoked_at = now() - interval '1 hour'
                 and private.pro_until(buyer) = now() - interval '1 hour'
                 and (select outcome = 'updated' and type = 'REFUND'
                      from private.apple_notifications
                      where notification_uuid = '00000000-0000-4000-8000-000000000001'), false);

    -- Dieselbe Meldung noch einmal, auch mit anderem Inhalt: wirkt nicht.
    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000001', 'REFUND_REVERSED', null, 'Production',
        now() + interval '1 minute',
        abo, '9900000000000102', 'de.pasukistudio.elyrabudget.pro.yearly', 'subscription',
        'PURCHASED', t1, t1 + interval '1 year', null, false,
        now() + interval '1 minute', null, null, null, null);
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 18 doppelte Meldung wirkt nicht=' ||
        coalesce(res = 'duplicate' and p.revoked_at is not null, false);

    -- Rücknahme der Rückerstattung (neue Meldung, jünger signiert).
    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000002', 'REFUND_REVERSED', null, 'Production',
        now() + interval '1 minute',
        abo, '9900000000000102', 'de.pasukistudio.elyrabudget.pro.yearly', 'subscription',
        'PURCHASED', t1, t1 + interval '1 year', null, false,
        now() + interval '1 minute', null, null, null, null);
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 19 Rücknahme der Rückerstattung=' ||
        coalesce(res = 'updated' and p.revoked_at is null
                 and private.pro_until(buyer) = t1 + interval '1 year', false);

    -- Eine verspätete ältere Meldung (Rückerstattung, früher signiert) danach:
    -- nichts.
    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000003', 'REFUND', null, 'Production', now() - interval '2 hours',
        abo, '9900000000000102', 'de.pasukistudio.elyrabudget.pro.yearly', 'subscription',
        'PURCHASED', t1, t1 + interval '1 year', now() - interval '3 hours', false,
        now() - interval '2 hours', null, null, null, null);
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 20 verspätete ältere Meldung ändert nichts=' ||
        coalesce(res = 'stale' and p.revoked_at is null, false);

    -- Verlängerungsinfo: Apples Zahlungs-Kulanz zählt, ältere Info nicht.
    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000004', 'DID_FAIL_TO_RENEW', 'GRACE_PERIOD', 'Production',
        now() + interval '2 minutes',
        abo, '9900000000000102', 'de.pasukistudio.elyrabudget.pro.yearly', 'subscription',
        'PURCHASED', t1, t1 + interval '1 year', null, false,
        now() + interval '1 minute', null, true, t1 + interval '1 year' + interval '16 days',
        now() + interval '2 minutes');
    perform public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000005', 'DID_RENEW', null, 'Production',
        now() + interval '1 minute',
        abo, '9900000000000102', 'de.pasukistudio.elyrabudget.pro.yearly', 'subscription',
        'PURCHASED', t1, t1 + interval '1 year', null, false,
        now() + interval '1 minute', null, true, null, now() + interval '1 minute');
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 21 Zahlungs-Kulanz gespeichert, ältere Info überschreibt nicht=' ||
        coalesce(res = 'unchanged' and p.auto_renew
                 and p.grace_expires_at = t1 + interval '1 year' + interval '16 days'
                 and private.pro_until(buyer) = t1 + interval '1 year' + interval '16 days', false);

    -- appAccountToken: verknüpft nur einen noch freien Kauf.
    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000006', 'ONE_TIME_CHARGE', null, 'Production', now(),
        unlinked, unlinked, 'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime',
        'PURCHASED', now(), null, null, false, now(), partner, null, null, null);
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = unlinked;
    r := r || ' | 22 Token verknüpft freien Kauf=' ||
        coalesce(res = 'linked' and p.user_id = partner and p.linked_at = now()
                 and private.pro_until(partner) = 'infinity', false);

    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000007', 'DID_RENEW', null, 'Production', now() + interval '3 minutes',
        abo, '9900000000000102', 'de.pasukistudio.elyrabudget.pro.yearly', 'subscription',
        'PURCHASED', t1, t1 + interval '1 year', null, false,
        now() + interval '3 minutes', other, null, null, null);
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 23 Token nimmt verknüpftem Konto nichts weg=' ||
        coalesce(res = 'updated' and p.user_id = buyer, false);

    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000008', 'ONE_TIME_CHARGE', null, 'Production', now(),
        '9900000000000005', '9900000000000005', 'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime',
        'PURCHASED', now(), null, null, false, now(), gone, null, null, null);
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = '9900000000000005';
    r := r || ' | 24 Token eines fehlenden Kontos: Kauf ohne Konto=' ||
        coalesce(res = 'stored' and p.user_id is null and p.linked_at is null, false);

    -- Verknüpfen durch die App schlägt den Token (der letzte gewinnt).
    perform set_config('role', 'service_role', true);
    res := public.pro_link_purchase(other, unlinked, unlinked, 'Production',
        'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime', 'PURCHASED',
        now(), null, null, false, now());
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = unlinked;
    r := r || ' | 25 App-Verknüpfung schlägt Token=' ||
        coalesce(res = 'linked' and p.user_id = other, false);

    -- Meldungen ohne Kauf oder mit fremdem Produkt: nur festgehalten.
    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000009', 'TEST', null, 'Sandbox', now());
    ok := res = 'recorded';
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000010', 'ONE_TIME_CHARGE', null, 'Production', now(),
        '9900000000000006');
    perform set_config('role', 'postgres', true);
    r := r || ' | 26 ohne Kauf und fremdes Produkt nur festgehalten=' ||
        coalesce(ok and res = 'ignored'
                 and not exists (select 1 from private.pro_purchases where original_transaction_id = '9900000000000006')
                 and (select count(*) = 2 from private.apple_notifications
                      where notification_uuid in ('00000000-0000-4000-8000-000000000009',
                                                  '00000000-0000-4000-8000-000000000010')
                        and outcome in ('recorded', 'ignored')), false);

    -- Fehler mitten in der Meldung: auch die Meldung bleibt ungespeichert,
    -- damit Apple sie noch einmal schickt.
    perform set_config('role', 'service_role', true);
    begin
        perform public.pro_apply_apple_notification(
            '00000000-0000-4000-8000-000000000011', 'DID_RENEW', null, 'Production', now(),
            abo, 'kaputt', 'de.pasukistudio.elyrabudget.pro.yearly', 'subscription',
            'PURCHASED', now(), now() + interval '1 year', null, false, now());
        ok := false;
    exception when invalid_parameter_value then
        ok := true;
    end;
    perform set_config('role', 'postgres', true);
    r := r || ' | 27 Fehler: Meldung nicht gespeichert, Apple wiederholt=' ||
        coalesce(ok and not exists (select 1 from private.apple_notifications
                                    where notification_uuid = '00000000-0000-4000-8000-000000000011'), false);

    -- Verlängerungsinfo nur für einen passenden Abo-Kauf.
    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000012', 'DID_CHANGE_RENEWAL_STATUS', 'AUTO_RENEW_DISABLED', 'Sandbox',
        now() + interval '5 minutes',
        abo, '9900000000000102', 'de.pasukistudio.elyrabudget.pro.yearly', 'subscription',
        'PURCHASED', t1, t1 + interval '1 year', null, false,
        now() + interval '5 minutes', null, false, null, now() + interval '5 minutes');
    perform set_config('role', 'postgres', true);
    select * into p from private.pro_purchases where original_transaction_id = abo;
    r := r || ' | 28 Sandbox-Meldung ändert Production-Abo nicht=' ||
        coalesce(res = 'conflict' and p.auto_renew and p.environment = 'Production', false);

    -- Konto löschen: Kauf bleibt ohne Konto und lässt sich neu verknüpfen.
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', partner, 'role', 'authenticated')::text, true);
    perform public.delete_account();
    perform set_config('role', 'service_role', true);
    res := public.pro_apply_apple_notification(
        '00000000-0000-4000-8000-000000000013', 'ONE_TIME_CHARGE', null, 'Production', now(),
        '9900000000000007', '9900000000000007', 'de.pasukistudio.elyrabudget.pro.lifetime.v1', 'lifetime',
        'PURCHASED', now(), null, null, false, now(), partner, null, null, null);
    perform set_config('role', 'postgres', true);
    r := r || ' | 29 Token eines gelöschten Kontos verknüpft nicht=' ||
        coalesce(res = 'stored', false);

    -- Clients lesen weiter nichts.
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', buyer, 'role', 'authenticated')::text, true);
    begin
        perform count(*) from private.apple_notifications;
        r := r || ' | 30 Meldungen nicht lesbar=false';
    exception when insufficient_privilege then
        r := r || ' | 30 Meldungen nicht lesbar=true';
    end;

    raise exception 'ERGEBNIS%', r;
end;
$$;
