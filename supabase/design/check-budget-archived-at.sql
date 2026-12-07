-- Prüft budget-archived-at.sql mit einem erfundenen Nutzer und bricht
-- absichtlich ab, damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit
-- sechsmal true.
do $$
declare
    a uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    budget uuid := gen_random_uuid();
    archived uuid := gen_random_uuid();
    chosen timestamptz := '2026-03-15 12:00:00+00';
    value timestamptz;
    r text := '';
begin
    insert into auth.users (id) values (a);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    insert into public.households (id, name) values (area, 'Prüfung');
    insert into public.budgets (id, household_id, name) values (budget, area, 'B');

    -- Ältere App archiviert: nur is_archived.
    update public.budgets set is_archived = true where id = budget;
    select archived_at into value from public.budgets where id = budget;
    r := r || ' | 1 ohne Datum gestempelt=' || (value is not null);

    -- Upsert ohne die Spalte lässt das Datum stehen.
    update public.budgets set archived_at = chosen where id = budget;
    insert into public.budgets (id, household_id, name, is_archived)
    values (budget, area, 'B2', true)
    on conflict (id) do update set name = excluded.name, is_archived = excluded.is_archived;
    select archived_at into value from public.budgets where id = budget;
    r := r || ' | 2 alte App lässt das Datum=' || (value = chosen);

    update public.budgets set is_archived = false where id = budget;
    select archived_at into value from public.budgets where id = budget;
    r := r || ' | 3 Wiederherstellen leert=' || (value is null);

    update public.budgets set is_archived = true, archived_at = chosen where id = budget;
    select archived_at into value from public.budgets where id = budget;
    r := r || ' | 4 Datum der App gilt=' || (value = chosen);

    insert into public.budgets (id, household_id, name, is_archived)
    values (archived, area, 'Alt', true);
    select archived_at into value from public.budgets where id = archived;
    r := r || ' | 5 archiviert angelegt bekommt ein Datum=' || (value is not null);

    insert into public.budgets (id, household_id, name, archived_at)
    values (gen_random_uuid(), area, 'Aktiv', chosen) returning archived_at into value;
    r := r || ' | 6 aktiv hat nie ein Datum=' || (value is null);

    raise exception 'ERGEBNIS%', r;
end;
$$;
