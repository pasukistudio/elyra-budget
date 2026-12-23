-- Prüft budget-limit-history.sql mit einem erfundenen Nutzer und bricht
-- absichtlich ab, damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit
-- dreizehnmal true.
do $$
declare
    a uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    budget uuid := gen_random_uuid();
    today date := (now() at time zone 'Europe/Berlin')::date;
    month integer := (extract(year from today) * 12 + extract(month from today) - 1)::integer;
    value text;
    stamp timestamptz;
    seq bigint;
    refused boolean := false;
    r text := '';
begin
    insert into auth.users (id) values (a);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    insert into public.households (id, name) values (area, 'Prüfung');
    insert into public.budgets (id, household_id, name, spending_limit) values (budget, area, 'B', 100);

    select limit_history into value from public.budgets where id = budget;
    r := r || ' | 1 neu ist leer=' || (value = '');

    -- Wie eine ältere App: Upsert ohne die Spalte.
    insert into public.budgets (id, household_id, name, spending_limit) values (budget, area, 'B2', 100)
    on conflict (id) do update set name = excluded.name, spending_limit = excluded.spending_limit;
    select limit_history into value from public.budgets where id = budget;
    r := r || ' | 2 gleiches Limit bleibt leer=' || (value = '');

    insert into public.budgets (id, household_id, name, spending_limit) values (budget, area, 'B2', 150.5)
    on conflict (id) do update set name = excluded.name, spending_limit = excluded.spending_limit;
    select limit_history into value from public.budgets where id = budget;
    r := r || ' | 3 alte App ändert das Limit=' || (value = '0:100;' || month || ':150.5');

    update public.budgets set spending_limit = 200 where id = budget;
    select limit_history into value from public.budgets where id = budget;
    r := r || ' | 4 zweite Änderung im Monat ersetzt=' || (value = '0:100;' || month || ':200');

    -- now() steht in einer Transaktion still: ein altes Datum als Vergleich.
    perform set_config('role', 'postgres', true);
    alter table public.budgets disable trigger user;
    update public.budgets set updated_at = '2020-01-01' where id = budget;
    alter table public.budgets enable trigger user;
    perform set_config('role', 'authenticated', true);

    select change_seq into seq from public.budgets where id = budget;
    update public.budgets set limit_history = '0:80;24300:100;' || month || ':200' where id = budget;
    select limit_history, updated_at into value, stamp from public.budgets where id = budget;
    r := r || ' | 5 Verlauf der App bleibt=' || (value = '0:80;24300:100;' || month || ':200');
    r := r || ' | 6 zählt nicht als Änderung=' || (stamp = '2020-01-01'::timestamptz);
    r := r || ' | 7 andere Geräte erfahren es='
        || ((select change_seq from public.budgets where id = budget) > seq);

    update public.budgets set name = 'B3' where id = budget;
    select limit_history, updated_at into value, stamp from public.budgets where id = budget;
    r := r || ' | 8 anderes ändern lässt den Verlauf='
        || (value = '0:80;24300:100;' || month || ':200' and stamp > '2020-01-01'::timestamptz);

    begin
        update public.budgets set limit_history = 'x' where id = budget;
    exception when check_violation then refused := true;
    end;
    r := r || ' | 9 falsches Format abgelehnt=' || refused;

    update public.budgets set deleted_at = now() where id = budget;
    update public.budgets set name = '', spending_limit = 0 where id = budget;
    select limit_history into value from public.budgets where id = budget;
    r := r || ' | 10 Leeren nimmt den Verlauf mit=' || (value = '');

    -- Eine Sicherung holt das geleerte Budget zurück.
    insert into public.budgets (id, household_id, name, spending_limit, deleted_at)
    values (budget, area, 'B', 100, null)
    on conflict (id) do update set name = excluded.name,
        spending_limit = excluded.spending_limit, deleted_at = excluded.deleted_at;
    select limit_history into value from public.budgets where id = budget;
    r := r || ' | 11 zurückgeholt ohne Verlauf=' || (value = '');

    -- Mit Verlauf im selben Schritt.
    update public.budgets set deleted_at = now() where id = budget;
    update public.budgets set name = '', spending_limit = 0 where id = budget;
    update public.budgets set name = 'B', spending_limit = 100, deleted_at = null,
        limit_history = '0:80;24300:100' where id = budget;
    select limit_history into value from public.budgets where id = budget;
    r := r || ' | 12 mitgeschickter Verlauf bleibt=' || (value = '0:80;24300:100');

    -- Gelöscht, aber noch nicht geleert: Der Verlauf ist noch da.
    update public.budgets set deleted_at = now() where id = budget;
    update public.budgets set spending_limit = 120, deleted_at = null where id = budget;
    select limit_history into value from public.budgets where id = budget;
    r := r || ' | 13 vorhandener Verlauf läuft weiter='
        || (value = '0:80;24300:100;' || month || ':120');

    raise exception 'ERGEBNIS%', r;
end;
$$;
