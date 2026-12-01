-- Bereich im Konto löschen oder an ein Mitglied abgeben. Am 01.12.2026
-- einmalig ausgeführt (9 Prüffälle in check-area-ownership.sql erfüllt).
-- Nicht erneut ausführen.
begin;

-- Die App fragt vor dem Entfernen der Belege, ob sie löschen darf.
create function public.can_delete_household(household uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select private.is_owner(household);
$$;

-- Entfernt den Bereich mit allen Daten und Mitgliedschaften.
create function public.delete_household(household uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
    if not coalesce(private.is_owner(household), false) then
        raise exception 'only the owner can delete a household';
    end if;
    delete from public.households h where h.id = household;
    -- Nach dem Haushalt: Beim Entfernen der Daten läuft der Zähler noch mit.
    delete from private.household_counters c where c.household_id = household;
end;
$$;

-- Macht ein anderes Mitglied zum Besitzer; wer abgibt, bleibt Mitglied.
create function public.transfer_household(household uuid, successor uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
    if not coalesce(private.is_owner(household), false) then
        raise exception 'only the owner can hand over a household';
    end if;
    if successor = auth.uid() or not exists (
        select 1 from public.household_members m
        where m.household_id = household and m.user_id = successor
    ) then
        raise exception 'successor is not another member';
    end if;
    update public.household_members m set role = 'member'
    where m.household_id = household and m.user_id = auth.uid();
    update public.household_members m set role = 'owner'
    where m.household_id = household and m.user_id = successor;
    -- Offene Einladungen stammen vom bisherigen Besitzer.
    delete from public.household_invitations i
    where i.household_id = household and i.accepted_at is null;
end;
$$;

revoke all on function public.can_delete_household(uuid) from public, anon;
revoke all on function public.delete_household(uuid) from public, anon;
revoke all on function public.transfer_household(uuid, uuid) from public, anon;
grant execute on function public.can_delete_household(uuid) to authenticated;
grant execute on function public.delete_household(uuid) to authenticated;
grant execute on function public.transfer_household(uuid, uuid) to authenticated;

commit;
