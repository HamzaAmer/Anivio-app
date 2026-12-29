-- Anivio 0018: avatar uploads (gallery / cropped URL image).
-- FILE ONLY — apply only on Hamza's explicit order. Safe to re-run.
-- Public bucket: avatars are shown to other users in community and
-- comments, so reads are public; writes are owner-folder only.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 2097152, array['image/png','image/jpeg','image/webp'])
on conflict (id) do update
  set public = true,
      file_size_limit = 2097152,
      allowed_mime_types = array['image/png','image/jpeg','image/webp'];

-- After 0027/0028 the object list is owner-only (upsert needs to
-- see its own object; enumeration stays closed). Re-running this
-- file must not restore the public list policy.
do $guard$
begin
  drop policy if exists avatars_public_read on storage.objects;
  drop policy if exists avatars_owner_read on storage.objects;
  if exists (select 1 from pg_proc p
             join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public'
               and p.proname = 'limit_avatar_upload') then
    execute 'create policy avatars_owner_read on storage.objects '
      || 'for select to authenticated '
      || 'using (bucket_id = ''avatars'' '
      || 'and (storage.foldername(name))[1] = auth.uid()::text)';
  else
    execute 'create policy avatars_public_read on storage.objects '
      || 'for select to public using (bucket_id = ''avatars'')';
  end if;
end $guard$;

drop policy if exists avatars_owner_insert on storage.objects;
create policy avatars_owner_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists avatars_owner_update on storage.objects;
create policy avatars_owner_update on storage.objects
  for update to authenticated
  using (bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists avatars_owner_delete on storage.objects;
create policy avatars_owner_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text);
