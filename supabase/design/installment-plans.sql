-- Ratenzahlungen (#313). NOCH NICHT AUSGEFÜHRT.
-- Vor der ersten App-Version ausführen, die diese Tabelle abgleicht. Danach
-- check-installment-plans.sql laufen lassen.
--
-- Eigene Tabelle statt neuer Spalten in fixed_costs: App 1.6 und ältere lesen
-- sie nicht und buchen deshalb nichts über das Ende hinaus. Die Buchungen
-- verweisen wie bisher über transactions.fixed_cost_id (ohne Fremdschlüssel)
-- auf den Plan.
--
-- Setzt purge-deleted.sql voraus: private.purge_deleted wird ersetzt.
begin;

create table public.installment_plans (
    id uuid primary key,
    household_id uuid not null references public.households(id) on delete cascade,
    budget_id uuid,
    title text not null,
    -- Reguläre Rate. Die letzte Rate rechnet die App aus.
    amount numeric(14,2) not null default 0,
    total_amount numeric(14,2) not null default 0,
    paid_before_amount numeric(14,2) not null default 0,
    paid_before_count integer not null default 0,
    frequency text not null default 'monthly'
        check (frequency in ('daily','weekly','monthly','quarterly','halfYearly','yearly')),
    schedule text not null default 'fixedDay'
        check (schedule in ('fixedDay','firstDayOfMonth','middleOfMonth','lastDayOfMonth')),
    anchor_date date not null,
    configuration_effective_date date,
    day_of_month integer not null default 1 check (day_of_month between 1 and 31),
    automatic_booking boolean not null default true,
    reminder_enabled boolean not null default true,
    is_paused boolean not null default false,
    pause_until date,
    note text not null default '',
    skipped_occurrences text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    change_seq bigint not null default 0,
    deleted_at timestamptz,
    unique (id, household_id),
    foreign key (budget_id, household_id)
        references public.budgets (id, household_id)
        on delete set null (budget_id) deferrable initially deferred
);
create index on public.installment_plans (household_id, change_seq);

create trigger touch_updated_at before insert or update on public.installment_plans
for each row execute function private.touch_updated_at();
create trigger stamp_change before insert or update on public.installment_plans
for each row execute function private.stamp_change('household_id');

alter table public.installment_plans enable row level security;
create policy "members only" on public.installment_plans for all to authenticated
using (private.is_member(household_id))
with check (private.is_member(household_id));
revoke all on public.installment_plans from anon, authenticated;
-- Kein delete: Clients markieren nur.
grant select, insert, update on public.installment_plans to authenticated;

alter publication supabase_realtime add table public.installment_plans;

-- Gelöschte Pläne nach 30 Tagen leeren: Funktion aus purge-deleted.sql,
-- ergänzt um installment_plans.
create or replace function private.purge_deleted(older interval default interval '30 days')
returns integer
language plpgsql security definer set search_path = '' as $$
declare
    total integer := 0;
    n integer;
begin
    update public.transactions set
        budget_id = null, title = '', amount = 0, booked_at = 'epoch', note = '',
        type = 'expense', fixed_cost_id = null, fixed_cost_occurrence_date = null,
        fixed_cost_booking_automatic = null, savings_goal_id = null,
        savings_goal_covered_amount = null, savings_goal_occurrence_date = null,
        savings_contribution_id = null, round_up_original_amount = null,
        round_up_contribution_id = null, receipt_path = null, created_by = null
    where deleted_at is not null and updated_at <= now() - older
      and (title <> '' or note <> '' or amount <> 0 or receipt_path is not null);
    get diagnostics n = row_count;
    total := total + n;

    update public.savings_contributions set
        amount = 0, booked_at = 'epoch', note = '', occurrence_date = null,
        transaction_id = null
    where deleted_at is not null and updated_at <= now() - older
      and (note <> '' or amount <> 0 or transaction_id is not null);
    get diagnostics n = row_count;
    total := total + n;

    update public.savings_goals set
        budget_id = null, fixed_cost_id = null, name = '', target_amount = null,
        target_date = null, contribution_amount = 0, anchor_date = 'epoch',
        note = '', skipped_occurrences = ''
    where deleted_at is not null and updated_at <= now() - older
      and (name <> '' or note <> '' or contribution_amount <> 0
           or target_amount is not null);
    get diagnostics n = row_count;
    total := total + n;

    update public.fixed_costs set
        budget_id = null, title = '', amount = 0, anchor_date = 'epoch',
        configuration_effective_date = null, pause_until = null, note = '',
        skipped_occurrences = ''
    where deleted_at is not null and updated_at <= now() - older
      and (title <> '' or note <> '' or amount <> 0);
    get diagnostics n = row_count;
    total := total + n;

    update public.installment_plans set
        budget_id = null, title = '', amount = 0, total_amount = 0,
        paid_before_amount = 0, paid_before_count = 0, anchor_date = 'epoch',
        configuration_effective_date = null, pause_until = null, note = '',
        skipped_occurrences = ''
    where deleted_at is not null and updated_at <= now() - older
      and (title <> '' or note <> '' or amount <> 0 or total_amount <> 0);
    get diagnostics n = row_count;
    total := total + n;

    update public.budgets set name = '', spending_limit = 0
    where deleted_at is not null and updated_at <= now() - older
      and (name <> '' or spending_limit <> 0);
    get diagnostics n = row_count;
    total := total + n;

    update public.monthly_allocations set amount = 0
    where deleted_at is not null and updated_at <= now() - older
      and amount <> 0;
    get diagnostics n = row_count;
    total := total + n;

    return total;
end;
$$;

commit;
