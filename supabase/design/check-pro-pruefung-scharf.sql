-- Prüft pro-pruefung-scharf.sql (Teil A) mit erfundenen Nutzern und bricht
-- absichtlich ab, damit nichts davon bleibt. Setzt pro-pruefung.sql voraus und
-- ist erst nach Teil A sinnvoll; vorher sind neun Fälle false. Erwartet:
-- "ERGEBNIS" mit 14-mal true.
-- Schaltet im Lauf scharf und rechnet dabei alle Bereiche neu (wird mit
-- zurückgenommen): zu ruhiger Zeit ausführen.
do $$
declare
    owner uuid := gen_random_uuid();
    member uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    own uuid := gen_random_uuid();
    budget uuid := gen_random_uuid();
    n integer;
    seq bigint;
    r text := '';
begin
    insert into auth.users (id) values (owner), (member);
    update private.pro_config set enforce = false, enforced_since = null,
                                  grace = interval '7 days';

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (own, 'Eigen');
    insert into public.transactions (id, household_id, title, amount, booked_at)
    values (gen_random_uuid(), own, 'Eigen', 1, now());

    perform set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (area, 'Gemeinsam');
    insert into public.budgets (id, household_id, name) values (budget, area, 'B');
    insert into public.transactions (id, household_id, budget_id, title, amount, booked_at)
    values (gen_random_uuid(), area, budget, 'Miete', 500, now());
    insert into public.household_invitations (household_id, code_hash)
    values (area, encode(sha256(convert_to('pruefung-scharf', 'UTF8')), 'hex'));
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    perform public.accept_invitation('pruefung-scharf');

    -- Beitritt vor 30 Tagen, niemand hat Pro.
    perform set_config('role', 'postgres', true);
    update public.household_members set created_at = now() - interval '30 days'
    where household_id = area;
    perform private.refresh_sharing(area);

    -- Schalter aus: alles wie bisher.
    perform set_config('role', 'authenticated', true);
    select count(*) into n from public.transactions where household_id = area;
    seq := public.household_seq(area);
    r := r || ' | 1 Schalter aus: Mitglied liest und zählt wie bisher=' || (n = 1 and seq > 0);
    perform set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
    insert into public.household_invitations (household_id, code_hash)
    values (area, encode(sha256(convert_to('pruefung-scharf-2', 'UTF8')), 'hex'));
    r := r || ' | 2 Schalter aus: Einladen ohne Pro geht=true';

    perform set_config('role', 'postgres', true);
    update private.pro_config set enforce = true, enforced_since = now() - interval '60 days';

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    select count(*) into n from public.transactions where household_id = area;
    r := r || ' | 3 Pause: Mitglied liest nichts=' || (n = 0);
    begin
        insert into public.transactions (id, household_id, title, amount, booked_at)
        values (gen_random_uuid(), area, 'X', 1, now());
        r := r || ' | 4 Pause: Mitglied schreibt nichts=false';
    exception when insufficient_privilege then
        r := r || ' | 4 Pause: Mitglied schreibt nichts=true';
    end;
    begin
        seq := public.household_seq(area);
        r := r || ' | 5 Pause: kein Zählerstand für das Mitglied=false';
    exception when insufficient_privilege then
        r := r || ' | 5 Pause: kein Zählerstand für das Mitglied=true';
    end;
    begin
        insert into storage.objects (bucket_id, name)
        values ('receipts', area::text || '/' || gen_random_uuid()::text || '/beleg');
        r := r || ' | 6 Pause: kein Beleg-Upload=false';
    exception when insufficient_privilege then
        r := r || ' | 6 Pause: kein Beleg-Upload=true';
    end;
    select (select count(*) from public.households where id = area)
         + (select count(*) from public.household_members where household_id = area)
         + (select count(*) from public.transactions where household_id = own)
      into n;
    r := r || ' | 7 Pause: Bereich, Mitglieder und eigener Bereich bleiben sichtbar=' || (n = 4);

    perform set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
    begin
        insert into public.household_invitations (household_id, code_hash)
        values (area, encode(sha256(convert_to('pruefung-scharf-3', 'UTF8')), 'hex'));
        r := r || ' | 8 scharf: Einladen ohne Pro abgelehnt=false';
    exception when insufficient_privilege then
        r := r || ' | 8 scharf: Einladen ohne Pro abgelehnt=true';
    end;
    insert into public.transactions (id, household_id, title, amount, booked_at)
    values (gen_random_uuid(), area, 'Strom', 80, now());
    select count(*) into n from public.transactions where household_id = area;
    seq := public.household_seq(area);
    r := r || ' | 9 Pause: Besitzer liest und schreibt weiter=' || (n = 2 and seq > 0);

    -- Das Mitglied kauft: offen für alle, Einladen bleibt Sache des Besitzers.
    perform set_config('role', 'postgres', true);
    insert into private.pro_purchases
        (original_transaction_id, environment, product_id, kind, user_id, linked_at,
         expires_at, last_signed_at)
    values ('pruefung-scharf', 'Production', 'monthly', 'subscription', member, now(),
            now() + interval '30 days', now());
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    select count(*) into n from public.transactions where household_id = area;
    r := r || ' | 10 Kauf hebt die Pause auf, Änderungen kommen nach=' || (n = 2);
    perform set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
    begin
        insert into public.household_invitations (household_id, code_hash)
        values (area, encode(sha256(convert_to('pruefung-scharf-4', 'UTF8')), 'hex'));
        r := r || ' | 11 Einladen braucht eigenes Pro des Besitzers=false';
    exception when insufficient_privilege then
        r := r || ' | 11 Einladen braucht eigenes Pro des Besitzers=true';
    end;

    -- Notschalter.
    perform set_config('role', 'postgres', true);
    delete from private.pro_purchases where original_transaction_id = 'pruefung-scharf';
    update private.pro_config set enforce = false;
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', member, 'role', 'authenticated')::text, true);
    select count(*) into n from public.transactions where household_id = area;
    r := r || ' | 12 Notschalter hebt jede Sperre auf=' || (n = 2);

    perform set_config('role', 'postgres', true);
    update private.pro_config set enforce = true;
    perform set_config('role', 'authenticated', true);
    delete from public.household_members where household_id = area and user_id = member;
    get diagnostics n = row_count;
    r := r || ' | 13 Pause: Mitglied kann gehen=' || (n = 1);

    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '', true);
    begin
        seq := public.household_seq(area);
        r := r || ' | 14 ohne Anmeldung kein Zählerstand=false';
    exception when insufficient_privilege then
        r := r || ' | 14 ohne Anmeldung kein Zählerstand=true';
    end;

    raise exception 'ERGEBNIS%', r;
end;
$$;
