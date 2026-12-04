-- Bereich löschen, Belegdateien danach. Entwurf vom 04.12.2026, am
-- 04.12.2026 auf der Produktion ausgeführt (nach delete-account.sql).
-- Begründung: delete-household.md.
-- Prüfung: check-delete-household.sql (bricht absichtlich ab; alle neun
-- Fälle waren true).
--
-- Voraussetzung: delete-account.sql ist ausgeführt (Tabelle
-- private.pending_receipt_deletions und die Speicherregeln "members or
-- leavers ..."). Ohne sie bricht dieses Skript ab und ändert nichts.
-- Kann beliebig oft ausgeführt werden. delete_household bleibt unverändert,
-- damit ältere Apps weiter funktionieren.
begin;

do $$
begin
    if to_regclass('private.pending_receipt_deletions') is null then
        raise exception 'Zuerst delete-account.sql ausführen.';
    end if;
end;
$$;

-- Wie delete_household, merkt sich aber den Bereich für den, der löscht.
-- Damit darf er die Dateien danach noch entfernen (Regel über
-- private.may_handle_receipts). Der Bereich geht zuerst: Vorher ist nichts
-- Unumkehrbares geschehen, und schlägt das Löschen fehl, sind auch die Belege
-- noch da.
create or replace function public.delete_household_noted(household uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
    if not coalesce(private.is_owner(household), false) then
        raise exception 'only the owner can delete a household';
    end if;
    insert into private.pending_receipt_deletions (household_id, user_id)
    values (household, auth.uid())
    on conflict do nothing;
    delete from public.households h where h.id = household;
    -- Nach dem Haushalt: Beim Entfernen der Daten läuft der Zähler noch mit.
    delete from private.household_counters c where c.household_id = household;
end;
$$;

-- Die App ruft das auf, wenn der Ordner leer ist. Bleibt der Aufruf aus,
-- bleibt die Zeile als Merkzettel für Reste stehen.
create or replace function public.finish_household_deletion(household uuid) returns void
language sql security definer set search_path = '' as $$
    delete from private.pending_receipt_deletions p
    where p.user_id = auth.uid() and p.household_id = household;
$$;

revoke all on function public.delete_household_noted(uuid) from public, anon;
revoke all on function public.finish_household_deletion(uuid) from public, anon;
grant execute on function public.delete_household_noted(uuid) to authenticated;
grant execute on function public.finish_household_deletion(uuid) to authenticated;

commit;
