-- Prüft purge-deleted.sql mit einem erfundenen Nutzer und bricht absichtlich
-- ab, damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit sechsmal true.
do $$
declare
    a uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    budget uuid := gen_random_uuid();
    cost uuid := gen_random_uuid();
    goal uuid := gen_random_uuid();
    gone uuid := gen_random_uuid();
    kept uuid := gen_random_uuid();
    n integer;
    r text := '';
begin
    insert into auth.users (id) values (a);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);

    insert into public.households (id, name) values (area, 'Prüfung');
    insert into public.budgets (id, household_id, name, spending_limit)
    values (budget, area, 'B', 5);
    insert into public.fixed_costs (id, household_id, budget_id, title, amount, anchor_date)
    values (cost, area, budget, 'F', 5, current_date);
    insert into public.savings_goals (id, household_id, name, anchor_date, contribution_amount)
    values (goal, area, 'S', current_date, 5);
    insert into public.savings_contributions (id, household_id, savings_goal_id, amount, booked_at, note)
    values (gen_random_uuid(), area, goal, 5, now(), 'N');
    insert into public.monthly_allocations (id, household_id, month, amount)
    values (gen_random_uuid(), area, date_trunc('month', now())::date, 5);
    insert into public.transactions (id, household_id, budget_id, title, amount, booked_at, note)
    values (gone, area, budget, 'Weg', 5, now(), 'geheim'),
           (kept, area, budget, 'Bleibt', 5, now(), 'bleibt');

    -- Alles außer einer Buchung und dem Haushalt löschen.
    update public.transactions set deleted_at = now() where id = gone;
    update public.budgets set deleted_at = now() where household_id = area;
    update public.fixed_costs set deleted_at = now() where household_id = area;
    update public.savings_goals set deleted_at = now() where household_id = area;
    update public.savings_contributions set deleted_at = now() where household_id = area;
    update public.monthly_allocations set deleted_at = now() where household_id = area;

    begin
        perform private.purge_deleted(interval '0');
        r := r || ' | 1 Konten dürfen nicht leeren=false';
    exception when insufficient_privilege then
        r := r || ' | 1 Konten dürfen nicht leeren=true';
    end;

    perform set_config('role', 'postgres', true);
    perform private.purge_deleted(interval '30 days');
    select count(*) into n from public.transactions where id = gone and title = 'Weg';
    r := r || ' | 2 vor Ablauf bleibt der Inhalt=' || (n = 1);

    perform private.purge_deleted(interval '0');
    select count(*) into n from public.transactions
    where id = gone and title = '' and note = '' and amount = 0
      and budget_id is null and created_by is null;
    r := r || ' | 3 danach ist er weg, die Markierung bleibt=' || (n = 1);
    select (select count(*) from public.budgets where household_id = area and name = '')
         + (select count(*) from public.fixed_costs where household_id = area and title = '')
         + (select count(*) from public.savings_goals where household_id = area and name = '')
         + (select count(*) from public.savings_contributions where household_id = area and note = '' and amount = 0)
         + (select count(*) from public.monthly_allocations where household_id = area and amount = 0)
    into n;
    r := r || ' | 4 auch bei den anderen Arten=' || (n = 5);
    select count(*) into n from public.transactions
    where id = kept and title = 'Bleibt' and note = 'bleibt' and amount = 5;
    r := r || ' | 5 Vorhandenes bleibt=' || (n = 1);
    r := r || ' | 6 ein zweiter Lauf ändert nichts=' || (private.purge_deleted(interval '0') = 0);

    raise exception 'ERGEBNIS%', r;
end;
$$;
