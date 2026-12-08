-- !!! NOCH NICHT AUSFÜHREN !!!
--
-- Pro-Prüfung scharf schalten (#229, Schritt 7 in pro-pruefung.md). Erst
-- ausführen, wenn
--   * pro-pruefung.sql läuft und die Schattenphase (etwa zwei Wochen mit
--     echten Käufen) gezeigt hat, dass alle Zahler verknüpft sind,
--   * der nächtliche Abgleich mit Apple (Server API) läuft,
--   * eine App-Version mit Hinweisen und "Pause statt Fehler" breit verteilt ist,
--   * Supabase auf Pro umgestellt ist und die ersten Abos laufen (Entscheidung 9),
--   * die Datenschutzerklärung ergänzt ist.
--
-- Zwei Teile:
--   Teil A ergänzt die Regeln und household_seq. Solange private.pro_config.enforce = false ist,
--          ändert auch Teil A nichts (sharing_open und may_invite liefern
--          dann immer true). Kann beliebig oft ausgeführt werden.
--   Teil B schaltet scharf. Eigener Schritt, erst nach Teil A und einer
--          letzten Prüfung (check-pro-pruefung.sql).
-- Notschalter jederzeit: update private.pro_config set enforce = false;
-- hebt jede Sperre sofort auf, ohne die Regeln anzufassen.
--
-- Zurück auf den Stand vor Teil A: unten am Ende ("Rückweg").

-- Teil A: Regeln ------------------------------------------------------------
begin;

do $$
begin
    if to_regprocedure('private.sharing_open(uuid)') is null
       or to_regprocedure('private.may_invite()') is null then
        raise exception 'Zuerst pro-pruefung.sql ausführen.';
    end if;
end;
$$;

-- Die sieben Datentabellen: Lesen und Schreiben nur, solange der Bereich für
-- den Aufrufer offen ist. households, household_members, profiles und
-- user_area_prefs bleiben unverändert, damit Mitglieder ihren Bereich, die
-- Mitgliederliste und den Pausen-Hinweis sehen und den Bereich verlassen
-- können.
do $$
declare t text;
begin
    foreach t in array array[
        'monthly_allocations', 'budgets', 'fixed_costs', 'savings_goals',
        'savings_contributions', 'transactions', 'installment_plans'
    ] loop
        execute format('drop policy if exists "members only" on public.%I', t);
        execute format(
            'create policy "members only" on public.%I for all to authenticated
             using (private.is_member(household_id) and private.sharing_open(household_id))
             with check (private.is_member(household_id) and private.sharing_open(household_id))',
            t);
    end loop;
end;
$$;

-- Zählerstand: In der Pause sieht ein Mitglied keine Zeilen mehr, aber der
-- Zähler läuft weiter, weil der Besitzer abgleicht. Bekäme die App den
-- Zählerstand, würde sie ihn als erledigt merken und die Änderungen des
-- Besitzers aus der Pause nie nachladen (auch ältere Apps ohne
-- Pausen-Hinweis). Deshalb lehnt household_seq in der Pause mit 42501 ab: Die
-- App überspringt den Bereich (ältere Apps melden ihn als Problem) und holt
-- später alles nach. Für Nicht-Mitglieder wie bisher kein Wert.
create or replace function public.household_seq(household uuid) returns bigint
language plpgsql stable security definer set search_path = '' as $$
begin
    if not private.is_member(household) then
        return null;
    end if;
    if not private.sharing_open(household) then
        raise exception 'sharing paused' using errcode = '42501';
    end if;
    return coalesce(
        (select c.seq from private.household_counters c where c.household_id = household), 0);
end;
$$;
revoke all on function public.household_seq(uuid) from public, anon;
grant execute on function public.household_seq(uuid) to authenticated;

-- Neue Einladungen nur mit eigenem Pro (Entscheidung 6). Lesen und Löschen
-- bestehender Einladungen bleibt dem Besitzer wie bisher. Ändern dürfen
-- Clients Einladungen nicht (kein update-Recht), die Regel deckt also nur das
-- Anlegen.
drop policy if exists "owners manage invitations" on public.household_invitations;
create policy "owners manage invitations" on public.household_invitations
for all to authenticated
using (private.is_owner(household_id))
with check (private.is_owner(household_id) and created_by = auth.uid()
            and private.may_invite());

-- Belege: Ablegen, Ersetzen und Entfernen nur, solange der Bereich offen ist.
-- Wer einen Bereich gerade mit dem Konto oder per delete_household_noted
-- entfernt hat, ist davon nicht betroffen: Für einen entfernten Bereich gibt es
-- keine Zeile in household_sharing, sharing_open ist dann true.
-- Lesen bleibt unverändert (Entscheidung offen, siehe pro-pruefung.md).
drop policy if exists "members add receipts" on storage.objects;
create policy "members add receipts" on storage.objects for insert to authenticated
with check (bucket_id = 'receipts'
            and private.is_member(((storage.foldername(name))[1])::uuid)
            and private.has_receipt_room(((storage.foldername(name))[1])::uuid)
            and private.sharing_open(((storage.foldername(name))[1])::uuid));

drop policy if exists "members replace receipts" on storage.objects;
create policy "members replace receipts" on storage.objects for update to authenticated
using (bucket_id = 'receipts'
       and private.is_member(((storage.foldername(name))[1])::uuid)
       and private.sharing_open(((storage.foldername(name))[1])::uuid))
with check (bucket_id = 'receipts'
            and private.is_member(((storage.foldername(name))[1])::uuid)
            and private.sharing_open(((storage.foldername(name))[1])::uuid));

drop policy if exists "members or leavers remove receipts" on storage.objects;
create policy "members or leavers remove receipts" on storage.objects for delete to authenticated
using (bucket_id = 'receipts'
       and private.may_handle_receipts(((storage.foldername(name))[1])::uuid)
       and private.sharing_open(((storage.foldername(name))[1])::uuid));

commit;

-- Teil B: scharf schalten -----------------------------------------------------
-- Erst nach Teil A. enforced_since setzt der Trigger; jeder geteilte Bereich
-- hat ab jetzt mindestens die Kulanz (Entscheidung 3). Alle Bereiche werden
-- dabei neu berechnet.
--
-- update private.pro_config set enforce = true;

-- Rückweg ----------------------------------------------------------------------
-- Stellt Regeln und household_seq wie vor Teil A her (schema.sql, sync.sql,
-- receipts.sql, delete-account.sql, installment-plans.sql).
--
-- begin;
-- update private.pro_config set enforce = false;
-- do $$
-- declare t text;
-- begin
--     foreach t in array array[
--         'monthly_allocations', 'budgets', 'fixed_costs', 'savings_goals',
--         'savings_contributions', 'transactions', 'installment_plans'
--     ] loop
--         execute format('drop policy if exists "members only" on public.%I', t);
--         execute format(
--             'create policy "members only" on public.%I for all to authenticated
--              using (private.is_member(household_id))
--              with check (private.is_member(household_id))', t);
--     end loop;
-- end;
-- $$;
-- create or replace function public.household_seq(household uuid) returns bigint
-- language plpgsql stable security definer set search_path = '' as $f$
-- begin
--     if not private.is_member(household) then
--         return null;
--     end if;
--     return coalesce(
--         (select c.seq from private.household_counters c where c.household_id = household), 0);
-- end;
-- $f$;
-- drop policy if exists "owners manage invitations" on public.household_invitations;
-- create policy "owners manage invitations" on public.household_invitations
-- for all to authenticated
-- using (private.is_owner(household_id))
-- with check (private.is_owner(household_id) and created_by = auth.uid());
-- drop policy if exists "members add receipts" on storage.objects;
-- create policy "members add receipts" on storage.objects for insert to authenticated
-- with check (bucket_id = 'receipts'
--             and private.is_member(((storage.foldername(name))[1])::uuid)
--             and private.has_receipt_room(((storage.foldername(name))[1])::uuid));
-- drop policy if exists "members replace receipts" on storage.objects;
-- create policy "members replace receipts" on storage.objects for update to authenticated
-- using (bucket_id = 'receipts'
--        and private.is_member(((storage.foldername(name))[1])::uuid))
-- with check (bucket_id = 'receipts'
--             and private.is_member(((storage.foldername(name))[1])::uuid));
-- drop policy if exists "members or leavers remove receipts" on storage.objects;
-- create policy "members or leavers remove receipts" on storage.objects for delete to authenticated
-- using (bucket_id = 'receipts'
--        and private.may_handle_receipts(((storage.foldername(name))[1])::uuid));
-- commit;
