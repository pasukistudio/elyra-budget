-- Belege im Supabase-Speicher. Am 01.12.2026 einmalig ausgeführt. Nicht erneut ausführen.
-- Der Pfad ist "haushalt/buchung/name"; Zugriff haben die Mitglieder des
-- Haushalts. In transactions.receipt_path (schema.sql) steht der Pfad.
-- Grenzen: 2 MB je Datei, 1 GB je Haushalt.
begin;

insert into storage.buckets (id, name, public, file_size_limit)
values ('receipts', 'receipts', false, 2097152);

-- Geprüft wird der schon belegte Platz, der Haushalt kann also um höchstens
-- eine Datei darüber liegen.
create function private.has_receipt_room(household uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select coalesce(sum((metadata ->> 'size')::bigint), 0) < 1073741824
    from storage.objects
    where bucket_id = 'receipts' and name like household::text || '/%';
$$;

create policy "members read receipts" on storage.objects for select to authenticated
using (bucket_id = 'receipts'
       and private.is_member(((storage.foldername(name))[1])::uuid));

create policy "members add receipts" on storage.objects for insert to authenticated
with check (bucket_id = 'receipts'
            and private.is_member(((storage.foldername(name))[1])::uuid)
            and private.has_receipt_room(((storage.foldername(name))[1])::uuid));

create policy "members replace receipts" on storage.objects for update to authenticated
using (bucket_id = 'receipts'
       and private.is_member(((storage.foldername(name))[1])::uuid))
with check (bucket_id = 'receipts'
            and private.is_member(((storage.foldername(name))[1])::uuid));

create policy "members remove receipts" on storage.objects for delete to authenticated
using (bucket_id = 'receipts'
       and private.is_member(((storage.foldername(name))[1])::uuid));

commit;
