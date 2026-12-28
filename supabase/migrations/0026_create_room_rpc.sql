-- Atomic room creation. Expiry is computed from server time, never
-- the phone clock: a device clock behind the server made a 1-hour
-- room violate rooms_expiry_max_week (expires_at <= created_at),
-- and the separate host-join insert could fail after the room row
-- already existed. One RPC inserts room + host membership together.
create or replace function public.create_room(
  p_title text,
  p_media_id integer,
  p_media_title text,
  p_episode integer,
  p_code text,
  p_is_public boolean,
  p_duration_seconds integer
) returns setof public.rooms
language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  target public.rooms;
  secs integer := least(greatest(coalesce(p_duration_seconds, 86400), 3600), 604800);
begin
  if caller is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if p_code is null or p_code !~ '^[A-Za-z0-9]{4,12}$' then
    raise exception 'bad room code' using errcode = '22023';
  end if;
  insert into public.rooms
    (host_id, title, media_id, media_title, episode, code, is_public, expires_at)
  values
    (caller, left(coalesce(p_title, ''), 80), p_media_id,
     coalesce(p_media_title, ''), greatest(coalesce(p_episode, 1), 1),
     upper(p_code), coalesce(p_is_public, true),
     now() + make_interval(secs => secs))
  returning * into target;
  insert into public.room_members (room_id, user_id, display_name)
  values (target.id, caller, '')
  on conflict (room_id, user_id) do nothing;
  return next target;
end $$;
revoke all on function public.create_room(text, integer, text, integer, text, boolean, integer)
  from public, anon;
grant execute on function public.create_room(text, integer, text, integer, text, boolean, integer)
  to authenticated;
notify pgrst, 'reload schema';
