-- Prüft budget-paused-periods.sql mit einem erfundenen Nutzer und bricht
-- absichtlich ab, damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit
-- viermal true und einmal true am Ende.
do $$
declare
    a uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    budget uuid := gen_random_uuid();
    value text;
    r text := '';
begin
    insert into auth.users (id) values (a);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    insert into public.households (id, name) values (area, 'Prüfung');
    insert into public.budgets (id, household_id, name) values (budget, area, 'B');

    select paused_periods into value from public.budgets where id = budget;
    r := r || ' | 1 neu ist leer=' || (value = '');

    update public.budgets set paused_periods = '24300:24303' where id = budget;
    insert into public.budgets (id, household_id, name)
    values (budget, area, 'B2')
    on conflict (id) do update set name = excluded.name;
    select paused_periods into value from public.budgets where id = budget;
    r := r || ' | 2 Upsert ohne Spalte lässt den Wert=' || (value = '24300:24303');

    update public.budgets set paused_periods = '24300:24303;24310:24312' where id = budget;
    select paused_periods into value from public.budgets where id = budget;
    r := r || ' | 3 mehrere Lücken=' || (value = '24300:24303;24310:24312');

    select (select is_hidden from public.budgets where id = budget)::text into value;
    r := r || ' | 4 is_hidden neu falsch=' || (value = 'false');
    update public.budgets set is_hidden = true where id = budget;
    insert into public.budgets (id, household_id, name) values (budget, area, 'B3')
    on conflict (id) do update set name = excluded.name;
    r := r || ' | 5 Upsert ohne Spalte lässt is_hidden=' || (select is_hidden from public.budgets where id = budget);

    raise exception 'ERGEBNIS%', r;
end;
$$;
