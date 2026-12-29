-- Anivio 0028: reviewer follow-up to 0027. Apply only on Hamza's
-- explicit order, after 0027. Safe to re-run.
-- Fixes: avatar upsert needs owner SELECT (0027 dropped all read
-- policies, breaking x-upsert), account deletion must not fail on
-- Supabase's storage delete-protection, start_dm rate limit, and
-- like-notification dedupe by liker id (not display name, which a
-- rename defeated).

begin;

-- Owner-only read: storage upsert (insert-or-update) must see the
-- existing object, but nobody may enumerate other users' files.
-- Public URLs keep working through the public bucket.
drop policy if exists avatars_public_read on storage.objects;
drop policy if exists avatars_owner_read on storage.objects;
create policy avatars_owner_read on storage.objects
  for select to authenticated
  using (bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text);

-- Deletion: the app removes the avatar file through the Storage
-- API first (that deletes the real object). This metadata delete is
-- only a backstop for old clients, and newer Supabase projects
-- reject direct storage.objects deletes via a protection trigger —
-- that must never brick account deletion for everyone.
create or replace function public.delete_account_now()
returns void
language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  session_id text := auth.jwt() ->> 'session_id';
begin
  if caller is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if not exists (
    select 1 from auth.sessions s
    where s.user_id = caller and s.id::text = session_id
      and s.created_at > now() - interval '10 minutes'
  ) then
    raise exception 'reauthentication_required' using errcode = '42501';
  end if;
  begin
    delete from storage.objects
    where bucket_id = 'avatars'
      and (storage.foldername(name))[1] = caller::text;
  exception when others then
    null; -- Storage API deletion in the app is the real path.
  end;
  delete from auth.users where id = caller;
end $$;
revoke all on function public.delete_account_now() from public, anon;
grant execute on function public.delete_account_now() to authenticated;

-- Like notifications dedupe on the liker's id, so renaming between
-- unlike/re-like cannot mint a second notification.
alter table public.notifications
  add column if not exists actor_id uuid
    references auth.users (id) on delete set null;
create unique index if not exists notifications_like_actor_idx
  on public.notifications (user_id, post_id, actor_id)
  where kind = 'like' and actor_id is not null;

create or replace function public.notify_on_like() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  owner uuid;
  who text;
begin
  select user_id into owner from public.posts where id = new.post_id;
  if owner is not null and owner <> new.user_id then
    select display_name into who from public.profiles where id = new.user_id;
    insert into public.notifications (user_id, kind, title, post_id, actor_id)
    values (owner, 'like', coalesce(nullif(who, ''), 'Someone'),
            new.post_id, new.user_id)
    on conflict (user_id, post_id, actor_id)
      where kind = 'like' and actor_id is not null do nothing;
  end if;
  return new;
end $$;
revoke all on function public.notify_on_like()
  from public, anon, authenticated;

create or replace function public.notify_on_reply() returns trigger
language plpgsql security definer set search_path = '' as $$
declare owner uuid;
begin
  select user_id into owner from public.posts where id = new.post_id;
  if owner is not null and owner <> new.user_id then
    insert into public.notifications (user_id, kind, title, post_id, actor_id)
    values (owner, 'reply', coalesce(nullif(new.author_name, ''), 'Someone'),
            new.post_id, new.user_id);
  end if;
  return new;
end $$;
revoke all on function public.notify_on_reply()
  from public, anon, authenticated;

-- start_dm: rate-limit NEW conversations only; reopening an
-- existing chat stays free.
create or replace function public.start_dm(target text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  other uuid;
  a uuid;
  b uuid;
  cid uuid;
begin
  if me is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from public.profiles
                 where id = me and username is not null) then
    raise exception 'username required';
  end if;
  select id into other from public.profiles
  where lower(username) = lower(coalesce(target, ''));
  if other is null then raise exception 'user not found'; end if;
  if other = me then raise exception 'cannot message yourself'; end if;
  if public.dm_blocked(me, other) then
    raise exception 'cannot message this user';
  end if;
  a := least(me, other);
  b := greatest(me, other);
  select id into cid from public.dm_conversations
  where user_a = a and user_b = b;
  if cid is not null then return cid; end if;
  perform public.enforce_rate_limit(me, 'start_dm', 5, 50);
  insert into public.dm_conversations (user_a, user_b) values (a, b)
  on conflict (user_a, user_b) do nothing;
  select id into cid from public.dm_conversations
  where user_a = a and user_b = b;
  return cid;
end $$;
revoke all on function public.start_dm(text) from public, anon;
grant execute on function public.start_dm(text) to authenticated;

notify pgrst, 'reload schema';
commit;
