-- Konto löschen. Teil 1 (Funktion) wurde am 30.11.2026 ausgeführt. Die
-- Ergänzung "Belegdateien" (Merkliste und Zugriff für den, der geht) ist neu
-- und kann beliebig oft ausgeführt werden. Begründung und Rest-Risiken:
-- delete-account.md. Prüfung: check-delete-account.sql (bricht absichtlich ab).
begin;

-- Belegdateien -----------------------------------------------------------
-- Dateien lassen sich nur über die Storage-API entfernen (Zeilen in
-- storage.objects per SQL zu löschen lässt die Datei zurück). Dazu braucht der
-- Aufrufer Zugriff auf den Ordner, aber mit dem Konto verschwindet seine
-- Mitgliedschaft. Deshalb merkt sich delete_account, welche Bereiche es
-- entfernt, und erlaubt genau dem Gehenden, deren Dateien noch zu sehen und
-- zu löschen. Kein Verweis auf auth.users: Die Zeile überlebt das Konto.
create table if not exists private.pending_receipt_deletions (
    household_id uuid not null,
    user_id uuid not null,
    created_at timestamptz not null default now(),
    primary key (household_id, user_id)
);
alter table private.pending_receipt_deletions enable row level security;
-- Ohne Regeln und ohne Rechte: nur die Funktionen unten kommen heran.
revoke all on private.pending_receipt_deletions from public, anon, authenticated;

-- Mitglieder, und wer gerade einen Bereich mit dem Konto entfernt hat.
create or replace function private.may_handle_receipts(household uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select private.is_member(household)
        or exists (
            select 1 from private.pending_receipt_deletions p
            where p.household_id = household and p.user_id = auth.uid()
        );
$$;

-- Nur lesen und löschen; Ablegen und Ersetzen bleiben Mitgliedern vorbehalten.
drop policy if exists "members read receipts" on storage.objects;
drop policy if exists "members remove receipts" on storage.objects;
drop policy if exists "members or leavers read receipts" on storage.objects;
drop policy if exists "members or leavers remove receipts" on storage.objects;

create policy "members or leavers read receipts" on storage.objects for select to authenticated
using (bucket_id = 'receipts'
       and private.may_handle_receipts(((storage.foldername(name))[1])::uuid));

create policy "members or leavers remove receipts" on storage.objects for delete to authenticated
using (bucket_id = 'receipts'
       and private.may_handle_receipts(((storage.foldername(name))[1])::uuid));

-- Konto löschen -----------------------------------------------------------
-- Haushalte mit weiteren Mitgliedern gehen an das dienstälteste Mitglied,
-- Haushalte ohne andere Mitglieder werden mit allen Daten entfernt. Deren
-- Dateien merkt sich die Funktion für die App (siehe oben).
create or replace function public.delete_account() returns void
language plpgsql security definer set search_path = '' as $$
declare
    me uuid := auth.uid();
    owned record;
    successor uuid;
begin
    if me is null then
        raise exception 'account required';
    end if;

    for owned in
        select household_id from public.household_members
        where user_id = me and role = 'owner'
    loop
        select id into successor from public.household_members
        where household_id = owned.household_id and user_id <> me
        order by created_at, id
        limit 1;

        if successor is null then
            insert into private.pending_receipt_deletions (household_id, user_id)
            values (owned.household_id, me)
            on conflict do nothing;
            delete from public.households where id = owned.household_id;
            delete from private.household_counters where household_id = owned.household_id;
        else
            update public.household_members set role = 'owner' where id = successor;
        end if;
    end loop;

    -- Profil, Einstellungen und Mitgliedschaften hängen am Nutzer.
    delete from auth.users where id = me;
end;
$$;

-- Die App ruft das auf, wenn sie die Dateien entfernt hat. Bleibt der Aufruf
-- aus, bleibt die Zeile als Merkzettel für Reste stehen.
create or replace function public.finish_account_deletion() returns void
language sql security definer set search_path = '' as $$
    delete from private.pending_receipt_deletions where user_id = auth.uid();
$$;

revoke all on function public.delete_account() from public, anon;
grant execute on function public.delete_account() to authenticated;
revoke all on function public.finish_account_deletion() from public, anon;
grant execute on function public.finish_account_deletion() to authenticated;

commit;
