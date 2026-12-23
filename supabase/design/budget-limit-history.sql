-- Limits früherer Monate (#502).
--
-- Am 23.12.2026 auf dem Produktionsserver eingespielt und mit
-- check-budget-limit-history.sql geprüft. Rein ergänzend und beliebig oft
-- ausführbar.
--
-- budgets.spending_limit bleibt das Limit des laufenden Monats und aller
-- späteren. limit_history hält fest, was vorher galt:
--   „Monat:Limit;Monat:Limit“, aufsteigend, Betrag mit Punkt.
--   Monat = Jahr * 12 + Monat - 1 (gregorianisch); 0 = von Anfang an.
--   Ein Eintrag gilt ab seinem Monat bis zum nächsten Eintrag.
--   Monate vor dem ersten Eintrag: Das Budget gab es noch nicht (kein Limit).
--   Leer: nichts aufgezeichnet, spending_limit gilt für alle Monate.
--
-- Ältere Apps kennen die Spalte nicht, schicken sie nicht mit und lassen den
-- Wert beim Upsert stehen. Ändern sie das Limit, schreibt der Trigger den
-- Verlauf fort. Neue Apps laufen auch ohne die Spalte: Sie fragen sie eigens
-- ab, merken sich den Verlauf auf dem Gerät und laden ihn später hoch.
--
-- Zugriffsregeln und Rechte sind die der Tabelle budgets („members only“,
-- später mit sharing_open aus pro-pruefung-scharf.sql); die Spalte braucht
-- keine eigenen.
begin;

alter table public.budgets
    add column if not exists limit_history text not null default '';

-- Der Trigger liest Zahlen aus dem Text; anderes darf nicht hinein.
alter table public.budgets drop constraint if exists budgets_limit_history_format;
alter table public.budgets add constraint budgets_limit_history_format check (
    limit_history ~ '^([0-9]{1,6}:-?[0-9]+([.][0-9]+)?(;[0-9]{1,6}:-?[0-9]+([.][0-9]+)?)*)?$'
);

-- Trägt ein, dass new_limit ab diesem Monat gilt.
create or replace function private.budget_limit_history(
    history text, old_limit numeric, new_limit numeric, month integer
) returns text
language plpgsql immutable set search_path = '' as $$
declare
    entries text[] := string_to_array(
        case when history = '' then '0:' || trim_scale(old_limit)::text else history end, ';');
    n integer := cardinality(entries);
    last_month integer := split_part(entries[n], ':', 1)::integer;
begin
    if split_part(entries[n], ':', 2)::numeric = new_limit then
        return array_to_string(entries, ';');
    end if;
    if last_month >= month then
        entries[n] := last_month || ':' || trim_scale(new_limit)::text;
    else
        entries := entries || (month || ':' || trim_scale(new_limit)::text);
    end if;
    return array_to_string(entries, ';');
end;
$$;
revoke all on function private.budget_limit_history(text, numeric, numeric, integer)
    from public, anon, authenticated;

-- security definer, weil Clients die Hilfsfunktion nicht aufrufen dürfen.
create or replace function private.keep_budget_limit_history() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
    today date := (now() at time zone 'Europe/Berlin')::date;
begin
    if new.deleted_at is not null then
        -- purge_deleted leert Name und Limit; der Verlauf geht mit.
        if new.name = '' and new.spending_limit = 0 then
            new.limit_history := '';
        end if;
        return new;
    end if;

    -- Ein gelöschtes Budget kommt zurück (Sicherung, erneuter Import). Sein
    -- altes Limit kann schon geleert sein und wäre sonst als „0:0“ das Limit
    -- aller früheren Monate. Ohne Verlauf bleibt es deshalb dabei; ein
    -- mitgeschickter Verlauf bleibt, ein noch vorhandener läuft unten weiter.
    if old.deleted_at is not null and old.limit_history = '' then
        return new;
    end if;

    if new.spending_limit is distinct from old.spending_limit
       and new.limit_history = old.limit_history then
        new.limit_history := private.budget_limit_history(
            old.limit_history, old.spending_limit, new.spending_limit,
            (extract(year from today) * 12 + extract(month from today) - 1)::integer);
    elsif new.limit_history <> old.limit_history
       and to_jsonb(new) - array['limit_history', 'updated_at', 'change_seq']
         = to_jsonb(old) - array['limit_history', 'updated_at', 'change_seq'] then
        -- Nur der Verlauf wurde ergänzt. Der gilt nicht als Änderung des
        -- Budgets, sonst verlöre eine Änderung, die ein anderes Gerät ohne
        -- Netz gemacht hat, gegen ihn. change_seq zählt trotzdem weiter.
        new.updated_at := old.updated_at;
    end if;
    return new;
end;
$$;
revoke all on function private.keep_budget_limit_history() from public, anon, authenticated;

-- Trigger laufen nach Namen: Dieser muss nach touch_updated_at kommen.
drop trigger if exists zz_keep_budget_limit_history on public.budgets;
create trigger zz_keep_budget_limit_history before update on public.budgets
for each row execute function private.keep_budget_limit_history();

commit;
