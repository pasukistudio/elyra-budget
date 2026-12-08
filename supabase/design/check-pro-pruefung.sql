-- Prüft pro-pruefung.sql mit erfundenen Nutzern und Käufen und bricht
-- absichtlich ab, damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit
-- 28-mal true.
-- Einige Fälle schalten im Lauf scharf (enforce = true) und rechnen dabei alle
-- Bereiche neu. Das wird mit zurückgenommen, sperrt aber kurz die Zeilen in
-- private.household_sharing: zu ruhiger Zeit ausführen.
--
-- Zeit: now() steht in einer Transaktion still. "Tag 3" heißt deshalb: das Abo
-- lief vor drei Tagen ab, das zweite Mitglied kam vor 30 Tagen dazu.
do $$
declare
    owner uuid := gen_random_uuid();     -- Besitzer von "area"
    member uuid := gen_random_uuid();    -- zweites Mitglied von "area"
    stranger uuid := gen_random_uuid();  -- hat einen eigenen Bereich
    late uuid := gen_random_uuid();      -- tritt später bei
    area uuid := gen_random_uuid();
    alone uuid := gen_random_uuid();
    fresh uuid := gen_random_uuid();
    s record;
    n integer;
    ok boolean;
    r text := '';
begin
    insert into auth.users (id) values (owner), (member), (stranger), (late);
    -- Ausgangslage unabhängig vom Stand der Datenbank: Schattenphase, 7 Tage.
    update private.pro_config set enforce = false, enforced_since = null,
                                  grace = interval '7 days';

    -- Bereiche anlegen wie die App: der Besitzer wird per Trigger Mitglied.
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', stranger, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (alone, 'Allein');
    perform set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (area, 'Gemeinsam');
    insert into public.household_invitations (household_id, code_hash)
    values (area, encode(sha256(convert_to('pruefung-pro', 'UTF8')), 'hex'));
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    perform public.accept_invitation('pruefung-pro');

    perform set_config('role', 'postgres', true);
    select * into s from private.household_sharing where household_id = area;
    r := r || ' | 1 Beitritt macht geteilt, Frist ab Beitritt=' ||
        coalesce(s.shared and s.shared_since = now() and s.open_until = now() + interval '7 days', false);

    -- Das zweite Mitglied kam vor 30 Tagen dazu. Ohne Kauf ist der Bereich
    -- dann pausiert (Schattenphase: nur berechnet).
    update public.household_members set created_at = now() - interval '40 days'
    where household_id = area and user_id = owner;
    update public.household_members set created_at = now() - interval '30 days'
    where household_id = area and user_id = member;
    perform private.refresh_sharing(area);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    select * into s from public.sharing_status(area);
    r := r || ' | 2 ohne Pro pausiert, Schalter aus sperrt nie=' ||
        coalesce(s.state = 'paused' and not s.enforced and s.can_sync
                 and private.sharing_open(area) and private.may_invite(), false);

    -- Clients kommen an Käufe und Fristen nicht heran.
    begin
        select count(*) into n from private.pro_purchases;
        r := r || ' | 3 Käufe nicht lesbar=false';
    exception when insufficient_privilege then
        r := r || ' | 3 Käufe nicht lesbar=true';
    end;
    begin
        insert into private.pro_purchases
            (original_transaction_id, environment, product_id, kind, user_id, last_signed_at)
        values ('selbst', 'Production', 'lifetime', 'lifetime', member, now());
        r := r || ' | 4 Käufe nicht schreibbar=false';
    exception when insufficient_privilege then
        r := r || ' | 4 Käufe nicht schreibbar=true';
    end;
    begin
        update private.household_sharing set open_until = 'infinity';
        r := r || ' | 5 Fristen nicht schreibbar=false';
    exception when insufficient_privilege then
        r := r || ' | 5 Fristen nicht schreibbar=true';
    end;
    begin
        insert into private.pro_overrides (user_id, pro_until) values (member, 'infinity');
        r := r || ' | 6 Ausnahmen nicht schreibbar=false';
    exception when insufficient_privilege then
        r := r || ' | 6 Ausnahmen nicht schreibbar=true';
    end;
    begin
        perform private.has_pro(owner);
        r := r || ' | 7 Pro anderer nicht abfragbar=false';
    exception when insufficient_privilege then
        r := r || ' | 7 Pro anderer nicht abfragbar=true';
    end;

    -- Fremde Bereiche: keine Zeile.
    select count(*) into n from public.sharing_status(alone);
    r := r || ' | 8 fremder Bereich liefert nichts=' || (n = 0);

    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    begin
        select count(*) into n from public.sharing_status(area);
        r := r || ' | 9 ohne Anmeldung kein Status=false';
    exception when insufficient_privilege then
        r := r || ' | 9 ohne Anmeldung kein Status=true';
    end;

    -- Ab hier scharf, Übergangsfrist längst vorbei.
    perform set_config('role', 'postgres', true);
    update private.pro_config set enforce = true, enforced_since = now() - interval '60 days';

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    select * into s from public.sharing_status(area);
    r := r || ' | 10 scharf ohne Pro: Mitglied pausiert=' ||
        coalesce(s.state = 'paused' and s.enforced and not s.can_sync
                 and not private.sharing_open(area), false);
    perform set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
    select * into s from public.sharing_status(area);
    r := r || ' | 11 Besitzer gleicht weiter ab=' || coalesce(s.state = 'paused' and s.can_sync, false);
    r := r || ' | 12 Besitzer ohne Pro lädt nicht neu ein=' || (not private.may_invite());
    perform set_config('request.jwt.claims', json_build_object('sub', stranger, 'role', 'authenticated')::text, true);
    select * into s from public.sharing_status(alone);
    r := r || ' | 13 allein nie gesperrt=' || coalesce(s.state = 'active' and not s.shared and s.can_sync, false);

    -- Abo des Besitzers, als postgres angelegt wie später von der Edge Function.
    perform set_config('role', 'postgres', true);
    insert into private.pro_purchases
        (original_transaction_id, environment, product_id, kind, user_id, linked_at,
         expires_at, last_signed_at)
    values ('abo-1', 'Production', 'yearly', 'subscription', owner, now(),
            now() + interval '20 days', now());
    select * into s from private.household_sharing where household_id = area;
    r := r || ' | 14 Abo aktiv: offen bis Ablauf plus Kulanz=' ||
        coalesce(s.pro_until = now() + interval '20 days'
                 and s.open_until = now() + interval '27 days', false);

    update private.pro_purchases set expires_at = now() - interval '3 days' where original_transaction_id = 'abo-1';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    select * into s from public.sharing_status(area);
    r := r || ' | 15 Tag 3 nach Ablauf: Kulanz=' ||
        coalesce(s.state = 'grace' and s.can_sync and s.days_left = 4, false);

    perform set_config('role', 'postgres', true);
    update private.pro_purchases set expires_at = now() - interval '8 days' where original_transaction_id = 'abo-1';
    perform set_config('role', 'authenticated', true);
    select * into s from public.sharing_status(area);
    r := r || ' | 16 Tag 8 nach Ablauf: pausiert=' ||
        coalesce(s.state = 'paused' and not s.can_sync and s.days_left = 0, false);

    -- Apples Zahlungs-Kulanz zählt mit.
    perform set_config('role', 'postgres', true);
    update private.pro_purchases set grace_expires_at = now() + interval '2 days'
    where original_transaction_id = 'abo-1';
    perform set_config('role', 'authenticated', true);
    select * into s from public.sharing_status(area);
    r := r || ' | 17 Zahlungs-Kulanz von Apple zählt=' || coalesce(s.state = 'active' and s.can_sync, false);
    perform set_config('role', 'postgres', true);
    update private.pro_purchases set grace_expires_at = null where original_transaction_id = 'abo-1';

    -- Das zweite Mitglied kauft Lifetime: hebt die Pause auf, nie gesperrt.
    insert into private.pro_purchases
        (original_transaction_id, environment, product_id, kind, user_id, linked_at, last_signed_at)
    values ('lifetime-1', 'Production', 'lifetime', 'lifetime', member, now(), now());
    perform set_config('role', 'authenticated', true);
    select * into s from public.sharing_status(area);
    r := r || ' | 18 Zahlung durch zweites Mitglied hebt auf, Lifetime ohne Ende=' ||
        coalesce(s.state = 'active' and s.can_sync and s.open_until = 'infinity'
                 and s.days_left is null and s.my_pro_until = 'infinity', false);

    -- Rückerstattung des Lifetime-Kaufs: zurück zur Pause (seit 10 Tagen erstattet).
    perform set_config('role', 'postgres', true);
    update private.pro_purchases set revoked_at = now() - interval '10 days'
    where original_transaction_id = 'lifetime-1';
    perform set_config('role', 'authenticated', true);
    select * into s from public.sharing_status(area);
    r := r || ' | 19 Rückerstattung zählt nicht mehr=' || coalesce(s.state = 'paused' and not s.can_sync, false);

    -- Sandbox-Kauf zählt nur für Tester; geteilte Familien-Käufe nie.
    perform set_config('role', 'postgres', true);
    insert into private.pro_purchases
        (original_transaction_id, environment, product_id, kind, user_id, linked_at, last_signed_at)
    values ('sandbox-1', 'Sandbox', 'lifetime', 'lifetime', member, now(), now()),
           ('familie-1', 'Production', 'lifetime', 'lifetime', member, now(), now());
    update private.pro_purchases set ownership = 'FAMILY_SHARED' where original_transaction_id = 'familie-1';
    select open_until < now() into ok from private.household_sharing where household_id = area;
    r := r || ' | 20 Sandbox ohne Tester und Familienfreigabe zählen nicht=' || coalesce(ok, false);
    insert into private.pro_testers (user_id, note) values (member, 'Prüfung');
    select open_until = 'infinity' into ok from private.household_sharing where household_id = area;
    r := r || ' | 21 Sandbox mit Tester zählt=' || coalesce(ok, false);
    delete from private.pro_testers where user_id = member;
    select open_until < now() into ok from private.household_sharing where household_id = area;
    r := r || ' | 22 Tester entfernt: zählt wieder nicht=' || coalesce(ok, false);

    -- Ausnahme von Hand.
    insert into private.pro_overrides (user_id, pro_until, note) values (member, now() + interval '1 day', 'Prüfung');
    select open_until = now() + interval '8 days' into ok from private.household_sharing where household_id = area;
    r := r || ' | 23 Ausnahme zählt=' || coalesce(ok, false);
    delete from private.pro_overrides where user_id = member;

    -- Ein Kauf, zwei Konten: der letzte gewinnt. Der Besitzer bekommt ein neues
    -- Abo, verknüpft es dann aber von einem anderen Konto (stranger).
    update private.pro_purchases set expires_at = now() + interval '30 days'
    where original_transaction_id = 'abo-1';
    update private.pro_purchases set user_id = stranger, linked_at = now()
    where original_transaction_id = 'abo-1';
    select (select open_until < now() from private.household_sharing where household_id = area)
       and (select pro_until = now() + interval '30 days' from private.household_sharing where household_id = alone)
      into ok;
    r := r || ' | 24 neu verknüpfter Kauf wandert mit=' || coalesce(ok, false);

    -- Ein drittes Mitglied tritt einem neuen Bereich bei: Frist ab Beitritt,
    -- frühestens ab dem Scharfschalten.
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (fresh, 'Neu');
    perform set_config('role', 'postgres', true);
    insert into public.household_invitations (household_id, code_hash, created_by)
    values (fresh, encode(sha256(convert_to('pruefung-pro-neu', 'UTF8')), 'hex'), owner);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', late, 'role', 'authenticated')::text, true);
    perform public.accept_invitation('pruefung-pro-neu');
    select * into s from public.sharing_status(fresh);
    r := r || ' | 25 neues Mitglied: Kulanz ab Beitritt=' ||
        coalesce(s.state = 'grace' and s.can_sync and s.open_until = now() + interval '7 days', false);

    -- Scharfschalten (erstes Mal): jeder geteilte Bereich bekommt die Kulanz ab jetzt.
    perform set_config('role', 'postgres', true);
    update private.pro_config set enforce = false, enforced_since = null;
    update private.pro_config set enforce = true;
    select (select enforced_since = now() from private.pro_config)
       and (select open_until = now() + interval '7 days' from private.household_sharing where household_id = area)
      into ok;
    r := r || ' | 26 Scharfschalten gibt jedem geteilten Bereich 7 Tage=' || coalesce(ok, false);

    -- Mitglied geht: nicht mehr geteilt. Konto löschen: Kauf bleibt ohne Konto.
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', late, 'role', 'authenticated')::text, true);
    delete from public.household_members where household_id = fresh and user_id = late;
    perform set_config('role', 'postgres', true);
    select not shared and open_until is null into ok from private.household_sharing where household_id = fresh;
    r := r || ' | 27 Mitglied geht: nicht mehr geteilt=' || coalesce(ok, false);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    perform public.delete_account();
    perform set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
    perform public.delete_household(fresh);
    perform set_config('role', 'postgres', true);
    select (select count(*) = 3 from private.pro_purchases where user_id is null
             and original_transaction_id in ('lifetime-1', 'sandbox-1', 'familie-1'))
       and (select not shared from private.household_sharing where household_id = area)
       and not exists (select 1 from private.household_sharing where household_id = fresh)
      into ok;
    r := r || ' | 28 Konto und Bereich löschen klappen, Kauf bleibt=' || coalesce(ok, false);

    raise exception 'ERGEBNIS%', r;
end;
$$;
