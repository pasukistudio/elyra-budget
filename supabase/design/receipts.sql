-- Belege im Supabase-Speicher. Noch nicht ausgeführt.
-- Der Pfad ist "haushalt/buchung/name"; Zugriff haben die Mitglieder des
-- Haushalts. In transactions.receipt_path (schema.sql) steht der Pfad.
begin;

insert into storage.buckets (id, name, public, file_size_limit)
values ('receipts', 'receipts', false, 10485760);

create policy "members read receipts" on storage.objects for select to authenticated
using (bucket_id = 'receipts'
       and private.is_member(((storage.foldername(name))[1])::uuid));

create policy "members add receipts" on storage.objects for insert to authenticated
with check (bucket_id = 'receipts'
            and private.is_member(((storage.foldername(name))[1])::uuid));

create policy "members replace receipts" on storage.objects for update to authenticated
using (bucket_id = 'receipts'
       and private.is_member(((storage.foldername(name))[1])::uuid))
with check (bucket_id = 'receipts'
            and private.is_member(((storage.foldername(name))[1])::uuid));

create policy "members remove receipts" on storage.objects for delete to authenticated
using (bucket_id = 'receipts'
       and private.is_member(((storage.foldername(name))[1])::uuid));

commit;
