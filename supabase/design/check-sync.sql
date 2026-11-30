-- Prüft Zähler und Löschmarkierungen mit erfundenen Nutzern. Endet immer mit
-- einer Ausnahme, deshalb bleibt nichts gespeichert. Die Meldung ist das Ergebnis.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    h uuid := gen_random_uuid();
    budget uuid := gen_random_uuid();
    first_seq bigint;
    second_seq bigint;
    n integer;
    deleted timestamptz;
    r text := '';
begin
    insert into auth.users (id) values (a), (b);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);

    insert into public.households (id, name) values (h, 'Test');
    insert into public.budgets (id, household_id, name) values (budget, h, 'Essen');
    first_seq := public.household_seq(h);
    r := r || ' | 1 Zaehler laeuft=' || (first_seq >= 2);

    insert into public.budgets (id, household_id, name) values (budget, h, 'Neu')
    on conflict (id) do update set name = excluded.name;
    second_seq := public.household_seq(h);
    r := r || ' | 2 Upsert erhoeht Zaehler=' || (second_seq > first_seq);

    select count(*) into n from public.budgets
    where household_id = h and change_seq > first_seq and change_seq <= second_seq;
    r := r || ' | 3 Abholen findet die Aenderung=' || (n = 1);

    update public.budgets set deleted_at = now() where id = budget;
    update public.budgets set name = 'Wieder da', deleted_at = null where id = budget;
    select deleted_at into deleted from public.budgets where id = budget;
    r := r || ' | 4 Geloeschtes bleibt geloescht=' || (deleted is not null);

    begin
        delete from public.budgets where id = budget;
        r := r || ' | 5 hartes Loeschen verboten=false';
    exception when others then r := r || ' | 5 hartes Loeschen verboten=true';
    end;

    perform set_config('request.jwt.claims', json_build_object('sub', b)::text, true);
    r := r || ' | 6 Fremde sehen keinen Zaehler=' || (public.household_seq(h) is null);

    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    insert into public.household_invitations (household_id, code_hash)
    values (h, encode(sha256(convert_to('pruefung', 'UTF8')), 'hex'));
    perform set_config('request.jwt.claims', json_build_object('sub', b)::text, true);
    perform public.accept_invitation('pruefung');
    r := r || ' | 7 Mitglied sieht den Zaehler=' || (public.household_seq(h) is not null);
    begin
        update public.households set deleted_at = now() where id = h;
        r := r || ' | 8 Mitglied kann Haushalt nicht loeschen=false';
    exception when others then r := r || ' | 8 Mitglied kann Haushalt nicht loeschen=true';
    end;

    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    update public.households set deleted_at = now() where id = h;
    select deleted_at into deleted from public.households where id = h;
    r := r || ' | 9 Besitzer kann Haushalt loeschen=' || (deleted is not null);

    raise exception 'ERGEBNIS%', r;
end;
$$;
