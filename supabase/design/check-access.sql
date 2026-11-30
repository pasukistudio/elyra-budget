-- Prüft die Zugriffsregeln mit erfundenen Nutzern. Der Block endet immer mit
-- einer Ausnahme, deshalb bleibt nichts gespeichert. Die Meldung ist das Ergebnis.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    h uuid := gen_random_uuid();
    other uuid := gen_random_uuid();
    foreign_budget uuid := gen_random_uuid();
    n integer;
    r text := '';
begin
    insert into auth.users (id) values (a), (b);
    perform set_config('role', 'authenticated', true);

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (h, 'Test');
    select count(*) into n from public.households;
    r := r || ' | 1 A sieht eigenen Haushalt=' || (n = 1);
    insert into public.households (id, name) values (other, 'Zweiter');
    insert into public.budgets (id, household_id, name) values (foreign_budget, other, 'Fremd');

    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    select count(*) into n from public.households;
    r := r || ' | 2 B sieht nichts=' || (n = 0);
    select count(*) into n from public.budgets;
    r := r || ' | 3 B sieht keine Budgets=' || (n = 0);
    begin
        insert into public.budgets (id, household_id, name) values (gen_random_uuid(), h, 'Einbruch');
        r := r || ' | 4 B kann nicht schreiben=false';
    exception when others then r := r || ' | 4 B kann nicht schreiben=true';
    end;
    begin
        insert into public.household_members (household_id, user_id) values (h, b);
        r := r || ' | 5 B kann sich nicht selbst eintragen=false';
    exception when others then r := r || ' | 5 B kann sich nicht selbst eintragen=true';
    end;

    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated', 'is_anonymous', true)::text, true);
    begin
        insert into public.households (id, name) values (gen_random_uuid(), 'Anonym');
        r := r || ' | 6 anonym darf nichts anlegen=false';
    exception when others then r := r || ' | 6 anonym darf nichts anlegen=true';
    end;

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    insert into public.household_invitations (household_id, code_hash)
    values (h, encode(sha256(convert_to('geheim', 'UTF8')), 'hex'));
    begin
        insert into public.transactions (id, household_id, budget_id, title, amount, booked_at)
        values (gen_random_uuid(), h, foreign_budget, 'Quer', 1, now());
        set constraints all immediate;
        r := r || ' | 7 kein Verweis in fremden Haushalt=false';
    exception when others then r := r || ' | 7 kein Verweis in fremden Haushalt=true';
    end;

    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    perform public.accept_invitation('geheim');
    select count(*) into n from public.households;
    r := r || ' | 8 B sieht nach Einladung genau einen=' || (n = 1);
    insert into public.budgets (id, household_id, name) values (gen_random_uuid(), h, 'Gemeinsam');
    r := r || ' | 9 B darf danach schreiben=true';
    -- Seit sync.sql ist hartes Löschen ganz entzogen.
    begin
        delete from public.households where id = h;
        get diagnostics n = row_count;
        r := r || ' | 10 Mitglied kann Haushalt nicht loeschen=' || (n = 0);
    exception when others then r := r || ' | 10 Mitglied kann Haushalt nicht loeschen=true';
    end;
    begin
        perform public.accept_invitation('geheim');
        r := r || ' | 11 Code nur einmal=false';
    exception when others then r := r || ' | 11 Code nur einmal=true';
    end;
    delete from public.household_members where household_id = h and user_id = b;
    select count(*) into n from public.households;
    r := r || ' | 12 B kann austreten=' || (n = 0);

    perform set_config('role', 'anon', true);
    begin
        select count(*) into n from public.transactions;
        r := r || ' | 13 ohne Anmeldung kein Zugriff=' || (n = 0);
    exception when others then r := r || ' | 13 ohne Anmeldung kein Zugriff=true';
    end;

    raise exception 'ERGEBNIS%', r;
end;
$$;
