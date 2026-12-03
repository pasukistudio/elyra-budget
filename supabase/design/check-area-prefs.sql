-- Prüft area-prefs.sql mit erfundenen Nutzern und bricht absichtlich ab,
-- damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit vierzehnmal true.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    c uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    n integer;
    stamp timestamptz;
    r text := '';
begin
    insert into auth.users (id) values (a), (b), (c);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);

    -- Ein Bereich mit der alten Wahl am Bereich, zwei Mitglieder
    insert into public.households (id, name, sort_order, is_archived) values (area, 'Gemeinsam', 3, true);
    insert into public.household_invitations (household_id, code_hash)
    values (area, encode(sha256(convert_to('pruefung-wahl', 'UTF8')), 'hex'));
    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    perform public.accept_invitation('pruefung-wahl');

    -- Übernahme der bestehenden Werte (dieselbe Abfrage wie in area-prefs.sql)
    perform set_config('role', 'postgres', true);
    insert into public.user_area_prefs (user_id, household_id, sort_order, is_archived)
    select m.user_id, h.id, h.sort_order, h.is_archived
    from public.households h
    join public.household_members m on m.household_id = h.id and m.user_id = h.created_by
    where h.id = area and h.deleted_at is null
    on conflict (user_id, household_id) do nothing;
    select count(*) into n from public.user_area_prefs
    where user_id = a and household_id = area and sort_order = 3 and is_archived;
    r := r || ' | 1 Ersteller bekommt die alte Wahl=' || (n = 1);
    select count(*) into n from public.user_area_prefs where user_id = b;
    r := r || ' | 2 andere Mitglieder bekommen keine Zeile=' || (n = 0);

    -- Mitglied b legt seine eigene Wahl an und sieht nur sie
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    insert into public.user_area_prefs (user_id, household_id, sort_order, is_archived, updated_at)
    values (b, area, 1, false, '2000-01-01');
    select count(*), min(updated_at) into n, stamp from public.user_area_prefs;
    r := r || ' | 3 sieht nur die eigene Zeile=' || (n = 1);
    r := r || ' | 4 Serverzeit statt Geräteuhr=' || (stamp > '2020-01-01');

    -- Fremdzugriff
    begin
        insert into public.user_area_prefs (user_id, household_id, sort_order) values (a, area, 9);
        r := r || ' | 5 keine Zeile im Namen eines anderen=false';
    exception when others then
        r := r || ' | 5 keine Zeile im Namen eines anderen=true';
    end;
    update public.user_area_prefs set is_archived = true where user_id = a;
    get diagnostics n = row_count;
    r := r || ' | 6 fremde Zeile nicht änderbar=' || (n = 0);
    begin
        update public.user_area_prefs set household_id = gen_random_uuid() where user_id = b;
        r := r || ' | 7 Zuordnung nicht änderbar=false';
    exception when others then
        r := r || ' | 7 Zuordnung nicht änderbar=true';
    end;

    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true);
    select count(*) into n from public.user_area_prefs;
    r := r || ' | 8 Fremder sieht nichts=' || (n = 0);
    begin
        insert into public.user_area_prefs (user_id, household_id) values (c, area);
        r := r || ' | 9 Fremder kann nichts anlegen=false';
    exception when others then
        r := r || ' | 9 Fremder kann nichts anlegen=true';
    end;

    -- Jeder ändert nur für sich
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    update public.user_area_prefs set sort_order = 5, is_archived = false
    where user_id = a and household_id = area;
    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    select count(*) into n from public.user_area_prefs where sort_order = 1 and not is_archived;
    r := r || ' | 10 die Wahl eines Mitglieds berührt die anderen nicht=' || (n = 1);
    select count(*) into n from public.households where id = area and sort_order = 3 and is_archived;
    r := r || ' | 11 der Bereich selbst bleibt unverändert=' || (n = 1);

    -- Ohne Anmeldung nichts
    perform set_config('role', 'anon', true);
    begin
        perform count(*) from public.user_area_prefs;
        r := r || ' | 12 ohne Anmeldung kein Zugriff=false';
    exception when others then
        r := r || ' | 12 ohne Anmeldung kein Zugriff=true';
    end;

    -- Verlassen nimmt die Zeile mit; der Bereich nimmt den Rest mit
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    delete from public.household_members where household_id = area and user_id = b;
    perform set_config('role', 'postgres', true);
    select count(*) into n from public.user_area_prefs where user_id = b;
    r := r || ' | 13 Verlassen entfernt die Wahl=' || (n = 0);
    delete from public.households where id = area;
    select count(*) into n from public.user_area_prefs where household_id = area;
    r := r || ' | 14 Bereich löschen entfernt den Rest=' || (n = 0);

    raise exception 'ERGEBNIS%', r;
end;
$$;
