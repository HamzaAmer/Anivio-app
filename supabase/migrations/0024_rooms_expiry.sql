-- Rooms expiry: creator chooses duration, max 1 week, auto-delete.
-- PREPARED LOCALLY ONLY — apply after 0023. Safe to re-run.
alter table public.rooms add column if not exists expires_at timestamptz;
update public.rooms set expires_at = created_at + interval '7 days' where expires_at is null;
alter table public.rooms alter column expires_at set default (now() + interval '1 day');
alter table public.rooms alter column expires_at set not null;
alter table public.rooms drop constraint if exists rooms_expiry_max_week;
alter table public.rooms add constraint rooms_expiry_max_week
  check (expires_at > created_at and expires_at <= created_at + interval '7 days');
create index if not exists rooms_expires_idx on public.rooms (expires_at);
create or replace function public.cleanup_expired_rooms()
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  delete from public.rooms where expires_at <= now();
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.cleanup_expired_rooms() from public, anon;
grant execute on function public.cleanup_expired_rooms() to authenticated;
-- Expired rooms are inaccessible even before cleanup runs.
create or replace function public.can_access_room(target_room uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.rooms r
    where r.id = target_room and r.expires_at > now() and (
      r.is_public or r.host_id = auth.uid() or exists (
        select 1 from public.room_members m
        where m.room_id = r.id and m.user_id = auth.uid())));
$$;
-- Join by code refuses (and deletes) expired rooms: patch via trigger guard on members/messages.
create or replace function public.reject_expired_room()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.rooms where id = new.room_id and expires_at <= now()) then
    delete from public.rooms where id = new.room_id;
    raise exception 'room_expired';
  end if;
  return new;
end $$;
drop trigger if exists room_members_expiry on public.room_members;
create trigger room_members_expiry before insert on public.room_members
  for each row execute function public.reject_expired_room();
drop trigger if exists room_messages_expiry on public.room_messages;
create trigger room_messages_expiry before insert on public.room_messages
  for each row execute function public.reject_expired_room();
notify pgrst, 'reload schema';
