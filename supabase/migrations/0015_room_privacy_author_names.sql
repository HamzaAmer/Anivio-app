-- Anivio 0015: private-room privacy re-asserted + author names.
-- PREPARED LOCALLY 2026-12-22, NOT DEPLOYED. Apply manually in the
-- Supabase SQL editor after 0004+0012+0013 (safe to re-run).
--
-- 1. Private rooms: only public rooms, the host, and joined members
--    can read a room row (so its code never reaches outsiders);
--    membership in a private room comes only from join_room_by_code
--    (0013); room messages are member-only. This restates 0013 and
--    extends it to room_messages so the whole boundary is in one
--    place even if an earlier migration was skipped or drifted.
-- 2. Author names: posts/replies/room messages/room members are
--    stamped on the server from the profile display name, else the
--    username, else «مستخدم» — never the email local part the old
--    client used to send. Existing rows whose author name equals
--    the author's email local part are rewritten the same way.

begin;

-- ---------------------------------------------------------------- rooms
-- Re-running this file after 0024 (room expiry) must not drop the
-- expiry check: pick the definition that matches the live schema.
do $guard$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'rooms'
               and column_name = 'expires_at') then
    execute $fn$
      create or replace function public.can_access_room(target_room uuid)
      returns boolean
      language sql stable security definer set search_path = ''
      as $body$
        select auth.uid() is not null and exists (
          select 1 from public.rooms r
          where r.id = target_room and r.expires_at > now() and (
            r.is_public or r.host_id = auth.uid() or exists (
              select 1 from public.room_members m
              where m.room_id = r.id and m.user_id = auth.uid()
            )
          )
        );
      $body$;
    $fn$;
  else
    execute $fn$
      create or replace function public.can_access_room(target_room uuid)
      returns boolean
      language sql stable security definer set search_path = ''
      as $body$
        select auth.uid() is not null and exists (
          select 1 from public.rooms r
          where r.id = target_room and (
            r.is_public or r.host_id = auth.uid() or exists (
              select 1 from public.room_members m
              where m.room_id = r.id and m.user_id = auth.uid()
            )
          )
        );
      $body$;
    $fn$;
  end if;
end $guard$;
revoke all on function public.can_access_room(uuid) from public, anon;
grant execute on function public.can_access_room(uuid) to authenticated;

alter table public.rooms enable row level security;
alter table public.room_members enable row level security;
alter table public.room_messages enable row level security;

drop policy if exists rooms_read on public.rooms;
create policy rooms_read on public.rooms for select to authenticated
  using (public.can_access_room(id));

drop policy if exists room_members_read on public.room_members;
create policy room_members_read on public.room_members for select to authenticated
  using (public.can_access_room(room_id));

-- Direct membership inserts only for public rooms (or the host);
-- private rooms are joined exclusively through join_room_by_code.
drop policy if exists room_members_insert on public.room_members;
create policy room_members_insert on public.room_members for insert to authenticated
  with check (user_id = auth.uid() and exists (
    select 1 from public.rooms r
    where r.id = room_id and (r.is_public or r.host_id = auth.uid())
  ));

drop policy if exists room_members_update on public.room_members;
create policy room_members_update on public.room_members for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid() and public.can_access_room(room_id));

-- After 0027, chat is member-only (can_use_room_chat); re-running
-- this file must not reopen public-room chat to non-members.
do $guard$
begin
  drop policy if exists room_messages_read on public.room_messages;
  drop policy if exists room_messages_insert on public.room_messages;
  if exists (select 1 from pg_proc p
             join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public'
               and p.proname = 'can_use_room_chat') then
    execute 'create policy room_messages_read on public.room_messages '
      || 'for select to authenticated '
      || 'using (public.is_admin() or public.can_use_room_chat(room_id))';
    execute 'create policy room_messages_insert on public.room_messages '
      || 'for insert to authenticated '
      || 'with check (auth.uid() = user_id '
      || 'and public.can_use_room_chat(room_id))';
  else
    execute 'create policy room_messages_read on public.room_messages '
      || 'for select to authenticated '
      || 'using (public.can_access_room(room_id))';
    execute 'create policy room_messages_insert on public.room_messages '
      || 'for insert to authenticated '
      || 'with check (auth.uid() = user_id '
      || 'and public.can_access_room(room_id))';
  end if;
end $guard$;

revoke all on public.rooms, public.room_members, public.room_messages from anon;

-- ---------------------------------------------------------- author names
-- The one public name for an author: display name, else username,
-- else «مستخدم». Never anything derived from the email address.
create or replace function public.public_author_name(uid uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    nullif(btrim(p.display_name), ''),
    nullif(btrim(p.username), ''),
    'مستخدم'
  )
  from public.profiles p where p.id = uid;
$$;
revoke all on function public.public_author_name(uuid) from public, anon, authenticated;

-- Replaces the 0004 stamp (which required a username and blocked
-- posting without one): same trigger points, honest fallback.
create or replace function public.stamp_author_name() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  new.author_name := coalesce(public.public_author_name(new.user_id), 'مستخدم');
  return new;
end $$;

drop trigger if exists posts_stamp_author on public.posts;
create trigger posts_stamp_author before insert on public.posts
  for each row execute function public.stamp_author_name();
drop trigger if exists replies_stamp_author on public.replies;
create trigger replies_stamp_author before insert on public.replies
  for each row execute function public.stamp_author_name();
drop trigger if exists room_messages_stamp_author on public.room_messages;
create trigger room_messages_stamp_author before insert on public.room_messages
  for each row execute function public.stamp_author_name();

create or replace function public.stamp_member_name() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  new.display_name := coalesce(public.public_author_name(new.user_id), 'مستخدم');
  return new;
end $$;
drop trigger if exists room_members_stamp_name on public.room_members;
create trigger room_members_stamp_name before insert on public.room_members
  for each row execute function public.stamp_member_name();

-- Scrub history: rows stamped with the email local part by the old
-- client get the public name instead. A row whose author genuinely
-- chose that exact display name keeps an identical-looking value
-- only when it matches their display name/username already.
update public.posts t
set author_name = coalesce(public.public_author_name(t.user_id), 'مستخدم')
from auth.users u
where u.id = t.user_id
  and t.author_name = split_part(u.email, '@', 1)
  and t.author_name is distinct from coalesce(public.public_author_name(t.user_id), 'مستخدم');

update public.replies t
set author_name = coalesce(public.public_author_name(t.user_id), 'مستخدم')
from auth.users u
where u.id = t.user_id
  and t.author_name = split_part(u.email, '@', 1)
  and t.author_name is distinct from coalesce(public.public_author_name(t.user_id), 'مستخدم');

update public.room_messages t
set author_name = coalesce(public.public_author_name(t.user_id), 'مستخدم')
from auth.users u
where u.id = t.user_id
  and t.author_name = split_part(u.email, '@', 1)
  and t.author_name is distinct from coalesce(public.public_author_name(t.user_id), 'مستخدم');

update public.room_members t
set display_name = coalesce(public.public_author_name(t.user_id), 'مستخدم')
from auth.users u
where u.id = t.user_id
  and t.display_name = split_part(u.email, '@', 1)
  and t.display_name is distinct from coalesce(public.public_author_name(t.user_id), 'مستخدم');

notify pgrst, 'reload schema';
commit;
