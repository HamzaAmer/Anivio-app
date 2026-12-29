-- Requires 0012. Enforce private room access at the database boundary.
begin;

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

drop policy if exists rooms_read on public.rooms;
create policy rooms_read on public.rooms for select to authenticated
  using (public.can_access_room(id));
drop policy if exists room_members_read on public.room_members;
create policy room_members_read on public.room_members for select to authenticated
  using (public.can_access_room(room_id));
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

create table if not exists public.room_join_attempts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  window_start timestamptz not null default now(),
  attempts integer not null default 0
);
alter table public.room_join_attempts enable row level security;
revoke all on public.room_join_attempts from public, anon, authenticated;

-- Re-running after 0024/0027 must keep refusing expired rooms
-- (the plain version inserts a member and trips reject_expired_room).
do $guard$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'rooms'
               and column_name = 'expires_at') then
    execute $fn$
create or replace function public.join_room_by_code(room_code text)
returns setof public.rooms
language plpgsql security definer set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  target public.rooms;
  attempt_count integer;
begin
  if caller is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  insert into public.room_join_attempts as rate (user_id, attempts)
    values (caller, 1)
    on conflict (user_id) do update set
      attempts = case when rate.window_start < now() - interval '1 minute'
        then 1 else rate.attempts + 1 end,
      window_start = case when rate.window_start < now() - interval '1 minute'
        then now() else rate.window_start end
    returning attempts into attempt_count;
  -- Empty responses preserve the attempt counter for failed guesses.
  if attempt_count > 20 or room_code is null
      or room_code !~ '^[A-Za-z0-9]{4,12}$' then return; end if;
  select * into target from public.rooms
  where code = upper(room_code) and expires_at > now();
  if not found then return; end if;
  insert into public.room_members(room_id, user_id, display_name)
    values (target.id, caller, '')
    on conflict (room_id, user_id) do nothing;
  return next target;
end;
$$;
    $fn$;
  else
    execute $fn$
create or replace function public.join_room_by_code(room_code text)
returns setof public.rooms
language plpgsql security definer set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  target public.rooms;
  attempt_count integer;
begin
  if caller is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  insert into public.room_join_attempts as rate (user_id, attempts)
    values (caller, 1)
    on conflict (user_id) do update set
      attempts = case when rate.window_start < now() - interval '1 minute'
        then 1 else rate.attempts + 1 end,
      window_start = case when rate.window_start < now() - interval '1 minute'
        then now() else rate.window_start end
    returning attempts into attempt_count;
  -- Empty responses preserve the attempt counter for failed guesses.
  if attempt_count > 20 or room_code is null
      or room_code !~ '^[A-Za-z0-9]{4,12}$' then return; end if;
  select * into target from public.rooms where code = upper(room_code);
  if not found then return; end if;
  insert into public.room_members(room_id, user_id, display_name)
    values (target.id, caller, '')
    on conflict (room_id, user_id) do nothing;
  return next target;
end;
$$;
    $fn$;
  end if;
end $guard$;
revoke all on function public.join_room_by_code(text) from public, anon;
grant execute on function public.join_room_by_code(text) to authenticated;
notify pgrst, 'reload schema';
commit;
