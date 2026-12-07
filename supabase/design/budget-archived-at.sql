-- Archivdatum für Budgets (#231). NOCH NICHT AUSGEFÜHRT.
-- Vor der ersten App-Version ausführen, die das Feld sendet. Danach
-- check-budget-archived-at.sql laufen lassen.
--
-- Ältere Apps kennen die Spalte nicht und schicken sie nicht mit; ein Upsert
-- ohne die Spalte lässt den Wert stehen. Archivieren und Wiederherstellen aus
-- ihnen erledigt der Trigger.
--
-- Schon archivierte Budgets bekommen den Zeitpunkt ihrer letzten Änderung.
begin;

alter table public.budgets add column archived_at timestamptz;

create function private.stamp_budget_archive() returns trigger
language plpgsql set search_path = '' as $$
begin
    if not new.is_archived then
        new.archived_at := null;
    elsif tg_op = 'INSERT' then
        new.archived_at := coalesce(new.archived_at, now());
    elsif not old.is_archived and new.archived_at is not distinct from old.archived_at then
        -- Archiviert, ohne ein Datum mitzuschicken.
        new.archived_at := now();
    end if;
    return new;
end;
$$;

-- Vor dem Trigger, damit das alte Änderungsdatum noch gilt. stamp_change
-- erhöht den Zähler, die Geräte laden die Zeilen also neu.
update public.budgets set archived_at = updated_at
where is_archived and deleted_at is null;

create trigger stamp_budget_archive before insert or update on public.budgets
for each row execute function private.stamp_budget_archive();

commit;
