-- Anivio 0004: unique usernames. File only, run it yourself in the SQL editor. Safe to re-run.
-- Requires 0001 to 0003.

alter table public.profiles add column if not exists username text;
alter table public.profiles add column if not exists username_changed_at timestamptz;

alter table public.profiles drop constraint if exists profiles_username_fmt;
alter table public.profiles add constraint profiles_username_fmt
  check (username is null or username ~ '^[a-z0-9_]{3,20}$');
create unique index if not exists profiles_username_lower_idx on public.profiles (lower(username));

create or replace function public.is_reserved_username(u text) returns boolean
language sql immutable as $$
  select lower(u) = any (array[
    'admin','administrator','anivio','support','help','moderator','mod','staff','official',
    'system','root','owner','team','security','contact','info','null','undefined','api','www'
  ]);
$$;

-- Live availability check while typing.
create or replace function public.username_available(u text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  u := lower(coalesce(u, ''));
  if u !~ '^[a-z0-9_]{3,20}$' or public.is_reserved_username(u) then
    return false;
  end if;
  return not exists (select 1 from public.profiles p where lower(p.username) = u and p.id <> auth.uid());
end $$;

-- Set or change the caller's username. First time is free; later changes once per 30 days.
create or replace function public.set_username(u text) returns void
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  cur record;
begin
  if me is null then raise exception 'not signed in'; end if;
  u := lower(coalesce(u, ''));
  if u !~ '^[a-z0-9_]{3,20}$' then raise exception 'invalid username'; end if;
  if public.is_reserved_username(u) then raise exception 'username reserved'; end if;
  insert into public.profiles (id) values (me) on conflict (id) do nothing;
  select username, username_changed_at into cur from public.profiles where id = me;
  if cur.username is not null and lower(cur.username) = u then return; end if;
  if cur.username is not null and cur.username_changed_at is not null
     and cur.username_changed_at > now() - interval '30 days' then
    raise exception 'username can be changed once every 30 days';
  end if;
  begin
    update public.profiles
       set username = u,
           username_changed_at = case when cur.username is null then null else now() end,
           updated_at = now()
     where id = me;
  exception when unique_violation then
    raise exception 'username taken';
  end;
end $$;

-- Other people can see username only, never email or settings.
create or replace view public.public_profiles as
  select id, username from public.profiles where username is not null;
revoke all on public.public_profiles from anon;
grant select on public.public_profiles to authenticated;

-- Posts and replies are stamped with the real username on the server. No username, no posting.
create or replace function public.stamp_author_name() returns trigger
language plpgsql security definer set search_path = public as $$
declare n text;
begin
  select username into n from public.profiles where id = new.user_id;
  if n is null then raise exception 'username required'; end if;
  new.author_name := n;
  return new;
end $$;
drop trigger if exists posts_stamp_author on public.posts;
create trigger posts_stamp_author before insert on public.posts
  for each row execute function public.stamp_author_name();
drop trigger if exists replies_stamp_author on public.replies;
create trigger replies_stamp_author before insert on public.replies
  for each row execute function public.stamp_author_name();

revoke execute on function public.username_available(text) from public, anon;
revoke execute on function public.set_username(text) from public, anon;
grant execute on function public.username_available(text) to authenticated;
grant execute on function public.set_username(text) to authenticated;

-- Usernames change only through set_username (so the 30 day rule can't be skipped).
revoke update on public.profiles from authenticated;
grant update (display_name, avatar_url, locale) on public.profiles to authenticated;
