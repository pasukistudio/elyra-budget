-- Einladung nicht verbrauchen, wenn sie jemand öffnet, der schon im Bereich ist
-- (Issue 497). Ersetzt accept_invitation aus schema.sql. Am 23.12.2026 auf dem
-- Produktionsserver eingespielt und mit check-invitation-member.sql geprüft.
--
-- Bisher wurde der Code auch dann als angenommen vermerkt; die eingeladene
-- Person kam damit nicht mehr hinein. Jetzt antwortet die Funktion Mitgliedern
-- mit derselben ID wie bisher und lässt den Code offen.
--
-- Unverändert: Name, Parameter, Rückgabe, Fehlertexte, security definer, leerer
-- search_path und die Rechte. Ältere iOS- und Android-Apps laufen weiter. Pro
-- und Pause hängen nicht an dieser Funktion, sondern an der Regel zum Anlegen
-- von Einladungen und an den Triggern von household_members; für Mitglieder
-- entstand auch bisher keine neue Zeile, die Trigger liefen also nicht.
--
-- Darf wiederholt werden. Vorher prüfen, dass die laufende Fassung der aus
-- schema.sql entspricht:
--   select pg_get_functiondef('public.accept_invitation(text)'::regprocedure);

begin;

create or replace function public.accept_invitation(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare invitation public.household_invitations;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;

    select * into invitation from public.household_invitations
    where code_hash = encode(sha256(convert_to(code, 'UTF8')), 'hex')
      and accepted_at is null and expires_at > now()
    for update;

    if not found then
        raise exception 'invitation invalid or expired';
    end if;

    -- Schon Mitglied (auch wer den Bereich verwaltet): Der Code bleibt offen.
    if private.is_member(invitation.household_id) then
        return invitation.household_id;
    end if;

    insert into public.household_members (household_id, user_id)
    values (invitation.household_id, auth.uid())
    on conflict (household_id, user_id) do nothing;

    update public.household_invitations
    set accepted_by = auth.uid(), accepted_at = now()
    where id = invitation.id;

    return invitation.household_id;
end;
$$;

revoke all on function public.accept_invitation(text) from public, anon;
grant execute on function public.accept_invitation(text) to authenticated;

commit;
