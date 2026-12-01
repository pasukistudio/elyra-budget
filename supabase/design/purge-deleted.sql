-- Leert nach 30 Tagen den Inhalt gelöschter Einträge. Die Zeile selbst bleibt
-- als Löschmarkierung (IDs, Haushalt, deleted_at), damit auch ein lange
-- ausgeschaltetes Gerät von der Löschung erfährt. Am 01.12.2026 einmalig
-- ausgeführt, alle sechs Prüffälle erfüllt. Nicht erneut ausführen.
begin;

-- Gerechnet wird mit updated_at (Serverzeit); deleted_at kommt von der Uhr des
-- Geräts. Die Bedingung auf den Inhalt trifft auch Einträge, die ein veraltetes
-- Gerät nach der Löschung noch einmal beschrieben hat.
create function private.purge_deleted(older interval default interval '30 days')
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

revoke all on function private.purge_deleted(interval) from public, anon, authenticated;

-- Jede Nacht um 3:17 Uhr (UTC). Pausiert das Projekt, holt der nächste Lauf
-- alles nach.
create extension if not exists pg_cron;
select cron.schedule('purge-deleted', '17 3 * * *', 'select private.purge_deleted()');

commit;
