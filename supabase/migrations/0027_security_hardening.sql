-- Anivio 0027: security-audit hardening.
-- PREPARED ON BRANCH ONLY — apply only on Hamza's explicit order,
-- after 0026. Safe to re-run.
--
-- Fixes: social-write spam (including like toggling and avatar
-- uploads), public-room chat readable/writable by non-members,
-- client-claimed rewards, avatar tracking URLs, oversized text/JSON,
-- member-name spoofing, block-pair probing, client-set timestamps,
-- avatar objects surviving account deletion, and an admin seed that
-- could have matched an unconfirmed pre-registration.

begin;

-- ------------------------------------------------------------------
-- Private rate-limit ledger. Counting source rows is not enough:
-- deleting a post/like must not reset the allowance. Events are
-- written only by the security-definer trigger below.
create table if not exists public.security_rate_events (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  action text not null check (char_length(action) between 1 and 40),
  created_at timestamptz not null default now()
);
create index if not exists security_rate_events_user_action_idx
  on public.security_rate_events (user_id, action, created_at desc);
alter table public.security_rate_events enable row level security;
revoke all on public.security_rate_events from public, anon, authenticated;

create or replace function public.enforce_rate_limit(
  p_user uuid,
  p_action text,
  p_minute_limit integer,
  p_day_limit integer
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_minute integer;
  v_day integer;
begin
  if p_user is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  -- Serialize one user's checks so parallel requests cannot all
  -- observe the same pre-limit count.
  perform pg_advisory_xact_lock(
    hashtextextended(p_user::text || ':' || p_action, 0));
  select
    count(*) filter (where created_at > now() - interval '1 minute'),
    count(*) filter (where created_at > now() - interval '1 day')
  into v_minute, v_day
  from public.security_rate_events
  where user_id = p_user and action = p_action
    and created_at > now() - interval '1 day';
  if (p_minute_limit is not null and v_minute >= p_minute_limit)
     or (p_day_limit is not null and v_day >= p_day_limit) then
    raise exception 'rate_limit_exceeded' using errcode = 'P0001';
  end if;
  insert into public.security_rate_events (user_id, action)
  values (p_user, p_action);
  -- Opportunistic cleanup keeps this table bounded per active user.
  delete from public.security_rate_events
  where user_id = p_user and action = p_action
    and created_at <= now() - interval '2 days';
end $$;
revoke all on function public.enforce_rate_limit(uuid, text, integer, integer)
  from public, anon, authenticated;

create or replace function public.social_rate_limit() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid;
begin
  -- Server time only: a client must not pin its row to the top of a
  -- feed (or backdate it around a rate window) with created_at.
  if tg_op = 'INSERT' then
    new.created_at := now();
  end if;
  -- if/elsif, not CASE: a CASE over NEW fields resolves every
  -- branch's field against this table's row and errors on tables
  -- that lack one of them.
  if tg_op = 'DELETE' then
    v_user := old.user_id;
  elsif tg_table_name = 'rooms' then
    v_user := new.host_id;
  elsif tg_table_name = 'reports' then
    v_user := new.reporter_id;
  else
    v_user := new.user_id;
  end if;
  case tg_table_name
    when 'posts' then
      perform public.enforce_rate_limit(v_user, 'post', 5, 50);
    when 'replies' then
      perform public.enforce_rate_limit(v_user, 'reply', 10, 200);
    when 'episode_comments' then
      perform public.enforce_rate_limit(v_user, 'episode_comment', 10, 200);
    when 'room_messages' then
      perform public.enforce_rate_limit(v_user, 'room_message', 30, 2000);
    when 'post_likes' then
      -- Insert and delete both count: toggling cannot mint a fresh
      -- notification for the post owner every few seconds.
      perform public.enforce_rate_limit(v_user, 'like_toggle', 30, 1000);
    when 'reports' then
      perform public.enforce_rate_limit(v_user, 'report', 5, 30);
    when 'rooms' then
      if (select count(*) from public.rooms
          where host_id = v_user and expires_at > now()) >= 3 then
        raise exception 'room_limit_exceeded' using errcode = 'P0001';
      end if;
      perform public.enforce_rate_limit(v_user, 'room_create', 2, 10);
    else
      null;
  end case;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
revoke all on function public.social_rate_limit()
  from public, anon, authenticated;

drop trigger if exists posts_rate_limit on public.posts;
create trigger posts_rate_limit before insert on public.posts
  for each row execute function public.social_rate_limit();
drop trigger if exists replies_rate_limit on public.replies;
create trigger replies_rate_limit before insert on public.replies
  for each row execute function public.social_rate_limit();
drop trigger if exists episode_comments_rate_limit on public.episode_comments;
create trigger episode_comments_rate_limit
  before insert on public.episode_comments
  for each row execute function public.social_rate_limit();
drop trigger if exists room_messages_rate_limit on public.room_messages;
create trigger room_messages_rate_limit before insert on public.room_messages
  for each row execute function public.social_rate_limit();
drop trigger if exists post_likes_rate_limit on public.post_likes;
create trigger post_likes_rate_limit before insert or delete on public.post_likes
  for each row execute function public.social_rate_limit();
drop trigger if exists reports_rate_limit on public.reports;
create trigger reports_rate_limit before insert on public.reports
  for each row execute function public.social_rate_limit();
drop trigger if exists rooms_rate_limit on public.rooms;
create trigger rooms_rate_limit before insert on public.rooms
  for each row execute function public.social_rate_limit();

-- One notification per liker/post, even across unlike/re-like.
create or replace function public.notify_on_like() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  owner uuid;
  who text;
begin
  select user_id into owner from public.posts where id = new.post_id;
  if owner is not null and owner <> new.user_id and not exists (
    select 1 from public.notifications n
    where n.user_id = owner and n.kind = 'like' and n.post_id = new.post_id
      and n.title = coalesce(
        nullif((select display_name from public.profiles
                where id = new.user_id), ''), 'Someone')
  ) then
    select display_name into who from public.profiles where id = new.user_id;
    insert into public.notifications (user_id, kind, title, post_id)
    values (owner, 'like', coalesce(nullif(who, ''), 'Someone'), new.post_id);
  end if;
  return new;
end $$;
revoke all on function public.notify_on_like()
  from public, anon, authenticated;

-- ------------------------------------------------------------------
-- moderation_gate (0022) used CASE over NEW fields, which resolves
-- every branch against the firing table's row: inserting a room
-- errored with 'record "new" has no field "sender_id"'. Restate
-- the same gate with if/elsif.
create or replace function public.moderation_gate() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid;
  v_muted_until timestamptz;
  v_banned_at timestamptz;
begin
  if tg_table_name = 'rooms' then
    v_user := new.host_id;
  elsif tg_table_name = 'dm_messages' then
    v_user := new.sender_id;
  else
    v_user := new.user_id;
  end if;
  if v_user is null or public.is_admin_user(v_user) then
    return new;
  end if;
  select muted_until, banned_at into v_muted_until, v_banned_at
  from public.user_moderation where user_id = v_user;
  if v_banned_at is not null then
    raise exception 'user_banned' using errcode = '42501';
  end if;
  if tg_table_name <> 'rooms'
     and v_muted_until is not null and v_muted_until > now() then
    raise exception 'user_muted' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function public.moderation_gate()
  from public, anon, authenticated;

-- ------------------------------------------------------------------
-- Room chat is for the host and joined members only. Public rooms
-- stay listable/joinable, but their chat is not world-readable.
create or replace function public.can_access_room(target_room uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.rooms r
    where r.id = target_room and r.expires_at > now() and (
      r.is_public or r.host_id = auth.uid() or exists (
        select 1 from public.room_members m
        where m.room_id = r.id and m.user_id = auth.uid()
      )
    )
  );
$$;
revoke all on function public.can_access_room(uuid) from public, anon;
grant execute on function public.can_access_room(uuid) to authenticated;

create or replace function public.can_use_room_chat(target_room uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.rooms r
    where r.id = target_room and r.expires_at > now() and (
      r.host_id = auth.uid() or exists (
        select 1 from public.room_members m
        where m.room_id = r.id and m.user_id = auth.uid()
      )
    )
  );
$$;
revoke all on function public.can_use_room_chat(uuid) from public, anon;
grant execute on function public.can_use_room_chat(uuid) to authenticated;

drop policy if exists room_messages_read on public.room_messages;
create policy room_messages_read on public.room_messages
  for select to authenticated
  using (public.is_admin() or public.can_use_room_chat(room_id));
drop policy if exists room_messages_insert on public.room_messages;
create policy room_messages_insert on public.room_messages
  for insert to authenticated
  with check (auth.uid() = user_id and public.can_use_room_chat(room_id));

-- A member cannot rename themselves to somebody else after joining.
drop trigger if exists room_members_stamp_name_update on public.room_members;
create trigger room_members_stamp_name_update
  before update on public.room_members
  for each row execute function public.stamp_member_name();

-- Joining by code refuses expired rooms instead of returning one.
create or replace function public.join_room_by_code(room_code text)
returns setof public.rooms
language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  target public.rooms;
  attempt_count integer;
begin
  if caller is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  insert into public.room_join_attempts as rate (user_id, attempts)
    values (caller, 1)
    on conflict (user_id) do update set
      attempts = case when rate.window_start < now() - interval '1 minute'
        then 1 else rate.attempts + 1 end,
      window_start = case when rate.window_start < now() - interval '1 minute'
        then now() else rate.window_start end
    returning attempts into attempt_count;
  if attempt_count > 20 or room_code is null
      or room_code !~ '^[A-Za-z0-9]{4,12}$' then
    return;
  end if;
  select * into target from public.rooms
  where code = upper(room_code) and expires_at > now();
  if not found then return; end if;
  insert into public.room_members (room_id, user_id, display_name)
  values (target.id, caller, '')
  on conflict (room_id, user_id) do nothing;
  return next target;
end $$;
revoke all on function public.join_room_by_code(text) from public, anon;
grant execute on function public.join_room_by_code(text) to authenticated;

-- Block state is visible only to a party to the pair. Internal
-- callers (DM insert, comment select) always pass auth.uid() as one
-- side, so they keep working; probing two other users returns false.
create or replace function public.dm_blocked(a uuid, b uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and auth.uid() in (a, b) and exists (
    select 1 from public.user_blocks
    where (blocker_id = a and blocked_id = b)
       or (blocker_id = b and blocked_id = a)
  );
$$;
revoke all on function public.dm_blocked(uuid, uuid) from public, anon;
grant execute on function public.dm_blocked(uuid, uuid) to authenticated;

-- ------------------------------------------------------------------
-- Avatar references: preset token or this account's own object in
-- the avatars bucket, stored as a relative token the app resolves
-- against its configured Supabase host. Arbitrary https URLs (IP
-- tracking pixels on the leaderboard) are rejected and scrubbed.
update public.profiles
set avatar_url = 'anivio-avatar-storage:' || id::text || '/avatar.png'
where avatar_url ~ '^https://[^/]+/storage/v1/object/public/avatars/[0-9a-fA-F-]{36}/avatar\.png(\?v=[0-9]+)?$'
  and split_part(
        split_part(avatar_url, '/storage/v1/object/public/avatars/', 2),
        '/', 1) = id::text;
update public.profiles set avatar_url = null
where avatar_url is not null
  and avatar_url !~ '^anivio-avatar:[0-9]{1,3}$'
  and avatar_url !~ '^anivio-avatar-storage:[0-9a-fA-F-]{36}/avatar\.png(\?v=[0-9]+)?$';
-- 0003 required https:// here; references are relative tokens now.
alter table public.app_profiles
  drop constraint if exists app_profiles_avatar_url_check;
update public.app_profiles set avatar_url = null
where avatar_url is not null
  and avatar_url !~ '^anivio-avatar-storage:[0-9a-fA-F-]{36}/avatar\.png(\?v=[0-9]+)?$';

create or replace function public.validate_avatar_reference()
returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  owner uuid;
begin
  if new.avatar_url is null then return new; end if;
  if tg_table_name = 'profiles' then
    owner := new.id;
  else
    owner := new.user_id;
  end if;
  if tg_table_name = 'profiles'
     and new.avatar_url ~ '^anivio-avatar:[0-9]{1,3}$' then
    return new;
  end if;
  if new.avatar_url !~ ('^anivio-avatar-storage:' || owner::text
       || '/avatar\.png(\?v=[0-9]+)?$') then
    raise exception 'avatar_url_not_allowed' using errcode = '22023';
  end if;
  return new;
end $$;
revoke all on function public.validate_avatar_reference()
  from public, anon, authenticated;
drop trigger if exists profiles_avatar_reference on public.profiles;
create trigger profiles_avatar_reference
  before insert or update of avatar_url on public.profiles
  for each row execute function public.validate_avatar_reference();
drop trigger if exists app_profiles_avatar_reference on public.app_profiles;
create trigger app_profiles_avatar_reference
  before insert or update of avatar_url on public.app_profiles
  for each row execute function public.validate_avatar_reference();

-- Public-bucket files stay reachable by their public URL, but the
-- object list itself is no longer enumerable through the API.
drop policy if exists avatars_public_read on storage.objects;

-- Avatar uploads: one canonical object per account (the app upserts
-- <uid>/avatar.png), a small object cap, and an upload rate limit.
create or replace function public.limit_avatar_upload() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_owner uuid;
begin
  if new.bucket_id <> 'avatars' then return new; end if;
  begin
    v_owner := (storage.foldername(new.name))[1]::uuid;
  exception when invalid_text_representation then
    raise exception 'avatar_path_not_allowed' using errcode = '22023';
  end;
  if new.name <> v_owner::text || '/avatar.png' then
    raise exception 'avatar_path_not_allowed' using errcode = '22023';
  end if;
  if tg_op = 'INSERT' and (
    select count(*) from storage.objects
    where bucket_id = 'avatars'
      and (storage.foldername(name))[1] = v_owner::text
  ) >= 3 then
    raise exception 'avatar_object_limit' using errcode = 'P0001';
  end if;
  perform public.enforce_rate_limit(v_owner, 'avatar_upload', 5, 30);
  return new;
end $$;
revoke all on function public.limit_avatar_upload()
  from public, anon, authenticated;
drop trigger if exists avatars_upload_limit on storage.objects;
create trigger avatars_upload_limit
  before insert or update on storage.objects
  for each row execute function public.limit_avatar_upload();

-- Account deletion removes the avatar object metadata too, so the
-- public URL stops resolving with the account.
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
  delete from storage.objects
  where bucket_id = 'avatars'
    and (storage.foldername(name))[1] = caller::text;
  delete from auth.users where id = caller;
end $$;
revoke all on function public.delete_account_now() from public, anon;
grant execute on function public.delete_account_now() to authenticated;

-- ------------------------------------------------------------------
-- Length caps. Existing oversized values are truncated/cleared
-- first so adding a constraint can never fail the migration.
update public.profiles set
  display_name = left(display_name, 80),
  avatar_url = left(avatar_url, 256);
update public.app_profiles set
  avatar_key = left(avatar_key, 64),
  avatar_url = left(avatar_url, 256);
update public.library_entries set
  title = left(title, 500), cover_url = left(cover_url, 2048);
update public.progress set
  position = left(position, 64), chapter_id = left(chapter_id, 256);
update public.posts set author_name = left(author_name, 80);
update public.replies set author_name = left(author_name, 80);
update public.notifications set title = left(title, 200);
update public.reports set target_id = left(target_id, 256);
update public.rooms set media_title = left(media_title, 500);
update public.room_members set display_name = left(display_name, 80);
update public.room_messages set author_name = left(author_name, 80);
update public.episode_comments set username = left(username, 80);
-- Oversized ids are hashed, not truncated: truncation could make
-- two ids collide, hashing keeps conversations and their messages
-- pointing at each other.
-- mia_messages.conversation_id references mia_conversations(id)
-- without ON UPDATE CASCADE, so hashing either side first violates
-- the FK when a >128-char conversation id exists. Drop the FK,
-- hash both sides to the same value, then re-add it unchanged.
do $$
declare
  fk_name text;
begin
  select con.conname into fk_name
  from pg_constraint con
  join pg_class rel on rel.oid = con.conrelid
  join pg_namespace nsp on nsp.oid = rel.relnamespace
  where nsp.nspname = 'public'
    and rel.relname = 'mia_messages'
    and con.contype = 'f'
    and exists (
      select 1 from pg_attribute att
      where att.attrelid = rel.oid
        and att.attname = 'conversation_id'
        and att.attnum = any (con.conkey));
  if fk_name is not null then
    execute format(
      'alter table public.mia_messages drop constraint %I', fk_name);
  end if;
end $$;
update public.mia_messages set conversation_id = 'h:' || md5(conversation_id)
where char_length(conversation_id) > 128;
update public.mia_conversations set id = 'h:' || md5(id)
where char_length(id) > 128;
update public.mia_messages set id = 'h:' || md5(id)
where char_length(id) > 128;
do $$
begin
  if not exists (
    select 1 from pg_constraint con
    join pg_class rel on rel.oid = con.conrelid
    join pg_namespace nsp on nsp.oid = rel.relnamespace
    where nsp.nspname = 'public'
      and rel.relname = 'mia_messages'
      and con.contype = 'f'
      and exists (
        select 1 from pg_attribute att
        where att.attrelid = rel.oid
          and att.attname = 'conversation_id'
          and att.attnum = any (con.conkey))
  ) then
    alter table public.mia_messages
      add constraint mia_messages_conversation_id_fkey
      foreign key (conversation_id)
      references public.mia_conversations (id) on delete cascade;
  end if;
end $$;
update public.mia_conversations set
  title = left(title, 200),
  context = case when pg_column_size(context) > 32768
    then null else context end,
  cap_medium = left(cap_medium, 40);
update public.mia_messages set
  text = left(text, 20000),
  reply = case when pg_column_size(reply) > 65536
    then null else reply end;
update public.user_settings set data = '{}'::jsonb
where pg_column_size(data) > 32768;
update public.bug_reports set tech_context = null
where pg_column_size(tech_context) > 8192;
update public.reward_ledger set ref = 'h:' || md5(ref)
where char_length(ref) > 256;
delete from public.reward_inventory where char_length(item_id) > 128;
delete from public.reward_titles where char_length(title_id) > 128;
update public.reward_equipped set
  frame = case when char_length(frame) > 128 then null else frame end,
  name_color = case when char_length(name_color) > 128 then null else name_color end,
  background = case when char_length(background) > 128 then null else background end,
  companion = case when char_length(companion) > 128 then null else companion end,
  mia_motion = case when char_length(mia_motion) > 128 then null else mia_motion end,
  mia_outfit = case when char_length(mia_outfit) > 128 then null else mia_outfit end,
  title_id = case when char_length(title_id) > 128
    then 'title_beginning' else title_id end;
update public.mia_daily_doors set
  choice = left(choice, 500), work_ref = left(work_ref, 256);

do $$
declare
  spec record;
begin
  for spec in
    select * from (values
      ('profiles', 'profiles_display_name_len',
       'char_length(display_name) <= 80'),
      ('profiles', 'profiles_avatar_url_len',
       'avatar_url is null or char_length(avatar_url) <= 256'),
      ('app_profiles', 'app_profiles_avatar_key_len',
       'char_length(avatar_key) <= 64'),
      ('app_profiles', 'app_profiles_avatar_url_len',
       'avatar_url is null or char_length(avatar_url) <= 256'),
      ('library_entries', 'library_title_len',
       'char_length(title) <= 500'),
      ('library_entries', 'library_cover_url_len',
       'cover_url is null or char_length(cover_url) <= 2048'),
      ('progress', 'progress_position_len',
       'char_length(position) <= 64'),
      ('progress', 'progress_chapter_id_len',
       'chapter_id is null or char_length(chapter_id) <= 256'),
      ('posts', 'posts_author_name_len',
       'char_length(author_name) <= 80'),
      ('replies', 'replies_author_name_len',
       'char_length(author_name) <= 80'),
      ('notifications', 'notifications_title_len',
       'char_length(title) <= 200'),
      ('reports', 'reports_target_id_len',
       'char_length(target_id) <= 256'),
      ('rooms', 'rooms_media_title_len',
       'char_length(media_title) <= 500'),
      ('room_members', 'room_members_display_name_len',
       'char_length(display_name) <= 80'),
      ('room_messages', 'room_messages_author_name_len',
       'char_length(author_name) <= 80'),
      ('episode_comments', 'episode_comments_username_len',
       'char_length(username) <= 80'),
      ('mia_conversations', 'mia_conversations_id_len',
       'char_length(id) <= 128'),
      ('mia_conversations', 'mia_conversations_title_len',
       'char_length(title) <= 200'),
      ('mia_conversations', 'mia_conversations_context_size',
       'context is null or pg_column_size(context) <= 32768'),
      ('mia_conversations', 'mia_conversations_cap_medium_len',
       'cap_medium is null or char_length(cap_medium) <= 40'),
      ('mia_messages', 'mia_messages_id_len',
       'char_length(id) <= 128'),
      ('mia_messages', 'mia_messages_conversation_id_len',
       'char_length(conversation_id) <= 128'),
      ('mia_messages', 'mia_messages_text_len',
       'char_length(text) <= 20000'),
      ('mia_messages', 'mia_messages_reply_size',
       'reply is null or pg_column_size(reply) <= 65536'),
      ('user_settings', 'user_settings_data_size',
       'pg_column_size(data) <= 32768'),
      ('bug_reports', 'bug_reports_tech_context_size',
       'tech_context is null or pg_column_size(tech_context) <= 8192'),
      ('reward_ledger', 'reward_ledger_ref_len',
       'char_length(ref) <= 256'),
      ('reward_inventory', 'reward_inventory_item_id_len',
       'char_length(item_id) <= 128'),
      ('reward_titles', 'reward_titles_title_id_len',
       'char_length(title_id) <= 128'),
      ('reward_equipped', 'reward_equipped_values_len',
       'coalesce(char_length(frame),0) <= 128 and '
       'coalesce(char_length(name_color),0) <= 128 and '
       'coalesce(char_length(background),0) <= 128 and '
       'coalesce(char_length(companion),0) <= 128 and '
       'coalesce(char_length(mia_motion),0) <= 128 and '
       'coalesce(char_length(mia_outfit),0) <= 128 and '
       'char_length(title_id) <= 128'),
      ('mia_daily_doors', 'mia_daily_doors_choice_len',
       'char_length(choice) <= 500'),
      ('mia_daily_doors', 'mia_daily_doors_work_ref_len',
       'char_length(work_ref) <= 256')
    ) as t(table_name, constraint_name, expression)
  loop
    execute format(
      'alter table public.%I drop constraint if exists %I',
      spec.table_name, spec.constraint_name);
    execute format(
      'alter table public.%I add constraint %I check (%s)',
      spec.table_name, spec.constraint_name, spec.expression);
  end loop;
end $$;

-- ------------------------------------------------------------------
-- Admin: only the owner's confirmed account. Removes any seed that
-- matched an unconfirmed pre-registration or another address.
delete from public.admin_users a
using auth.users u
where u.id = a.user_id
  and (lower(u.email) <> 'hamza2183amer@gmail.com'
       or u.email_confirmed_at is null);
insert into public.admin_users (user_id)
select id from auth.users
where lower(email) = 'hamza2183amer@gmail.com'
  and email_confirmed_at is not null
on conflict (user_id) do nothing;

-- ------------------------------------------------------------------
-- Rewards: the server verifies the claim instead of trusting it.
-- * comment: an actual post/reply/episode-comment by this user in
--   the last day that has not been rewarded yet; max 25 petals/day.
-- * episode/chapter: numeric media:unit ref, synced progress at or
--   past that unit, a minimum spacing between counted units, and a
--   daily stat cap. Points keep the existing 60/day cap.
-- * complete: library row actually marked completed; max 5 stats
--   and 100 petals per day.
-- Unverified claims return earned=0 without writing the ledger, so
-- a legitimate claim whose progress sync lands a moment later can
-- still be retried.
create or replace function public.rewards_earn(
  p_kind text, p_ref text default '')
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := auth.uid();
  v_today date := public.reward_today();
  v_amount integer;
  v_cap_room integer;
  v_ref text := coalesce(p_ref, '');
  v_media bigint;
  v_unit numeric;
  v_comment_id uuid;
  v_today_count integer;
  v_last_at timestamptz;
  d public.reward_daily%rowtype;
  w public.reward_wallets%rowtype;
  v_bonus integer := 0;
  v_new_titles text[] := '{}';
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  if p_kind not in ('episode','chapter','comment','login','complete') then
    raise exception 'bad_kind';
  end if;
  if char_length(v_ref) > 256 then raise exception 'bad_ref'; end if;
  perform public.reward_ensure(v_user);
  select * into w from public.reward_wallets
  where user_id = v_user for update;
  select * into d from public.reward_daily
  where user_id = v_user and day = v_today for update;

  v_amount := case p_kind
    when 'episode' then 10 when 'chapter' then 8
    when 'comment' then 5 when 'login' then 15
    when 'complete' then 50 end;

  if p_kind = 'comment' then
    select c.id into v_comment_id from (
      select id, created_at from public.posts where user_id = v_user
      union all
      select id, created_at from public.replies where user_id = v_user
      union all
      select id, created_at from public.episode_comments
      where user_id = v_user
    ) c
    where c.created_at > now() - interval '1 day'
      and not exists (
        select 1 from public.reward_ledger l
        where l.user_id = v_user and l.kind = 'comment'
          and l.ref = 'comment:' || c.id::text)
    order by c.created_at desc
    limit 1;
    if v_comment_id is null then
      return jsonb_build_object('earned', 0, 'unverified', true,
        'balance', w.balance, 'new_titles', '[]'::jsonb);
    end if;
    v_ref := 'comment:' || v_comment_id::text;
    select count(*) into v_today_count from public.reward_ledger
    where user_id = v_user and kind = 'comment' and day = v_today;
    if v_today_count >= 5 then
      -- No more comment petals today; the generic path below still
      -- records the comment and counts the daily quest.
      v_amount := 0;
    end if;
  elsif p_kind in ('episode','chapter') then
    if v_ref !~ '^-?[0-9]{1,12}:[0-9]{1,7}(\.[0-9]{1,3})?$' then
      return jsonb_build_object('earned', 0, 'unverified', true,
        'balance', w.balance, 'new_titles', '[]'::jsonb);
    end if;
    v_media := split_part(v_ref, ':', 1)::bigint;
    v_unit := split_part(v_ref, ':', 2)::numeric;
    if v_unit <= 0 or not exists (
      select 1 from public.progress p
      where p.user_id = v_user and p.media_id = v_media
        and p.kind = p_kind
        and p.position ~ '^[0-9]{1,7}(\.[0-9]{1,3})?$'
        and p.position::numeric >= v_unit
    ) then
      return jsonb_build_object('earned', 0, 'unverified', true,
        'balance', w.balance, 'new_titles', '[]'::jsonb);
    end if;
    select count(*), max(created_at) into v_today_count, v_last_at
    from public.reward_ledger
    where user_id = v_user and kind = p_kind and day = v_today;
    if v_today_count >= (case when p_kind = 'episode' then 40 else 200 end)
       or (v_last_at is not null and v_last_at > now() -
           case when p_kind = 'episode'
             then interval '3 minutes' else interval '45 seconds' end)
    then
      return jsonb_build_object('earned', 0, 'rate_limited', true,
        'balance', w.balance, 'new_titles', '[]'::jsonb);
    end if;
  elsif p_kind = 'complete' then
    if v_ref !~ '^-?[0-9]{1,12}$' then
      return jsonb_build_object('earned', 0, 'unverified', true,
        'balance', w.balance, 'new_titles', '[]'::jsonb);
    end if;
    v_media := v_ref::bigint;
    if not exists (
      select 1 from public.library_entries l
      where l.user_id = v_user and l.media_id = v_media
        and l.status = 'completed'
    ) then
      return jsonb_build_object('earned', 0, 'unverified', true,
        'balance', w.balance, 'new_titles', '[]'::jsonb);
    end if;
    select count(*) into v_today_count from public.reward_ledger
    where user_id = v_user and kind = 'complete' and day = v_today;
    if v_today_count >= 5 then
      return jsonb_build_object('earned', 0, 'rate_limited', true,
        'balance', w.balance, 'new_titles', '[]'::jsonb);
    elsif v_today_count >= 2 then
      v_amount := 0;
    end if;
  end if;

  if p_kind = 'login' then
    if d.login_done then
      return jsonb_build_object('earned', 0, 'balance', w.balance,
        'streak_days', w.streak_days, 'new_titles', '[]'::jsonb);
    end if;
    if w.last_active_day = v_today - 1 then
      w.streak_days := w.streak_days + 1;
    elsif w.last_active_day = v_today - 2
      and (w.freeze_week is null
           or w.freeze_week < date_trunc('week', v_today)::date) then
      w.streak_days := w.streak_days + 1;
      w.freeze_week := date_trunc('week', v_today)::date;
    elsif w.last_active_day is distinct from v_today then
      w.streak_days := 1;
    end if;
    update public.reward_wallets
      set streak_days = w.streak_days, last_active_day = v_today,
          freeze_week = w.freeze_week, updated_at = now()
      where user_id = v_user;
    update public.reward_daily set login_done = true
      where user_id = v_user and day = v_today;
    v_ref := v_today::text;
  end if;

  if p_kind in ('episode','chapter') then
    v_cap_room := 60 - d.cap_used;
    if v_cap_room <= 0 then
      insert into public.reward_ledger (user_id, kind, amount, ref, day)
      values (v_user, p_kind, 0, v_ref, v_today)
      on conflict (user_id, kind, ref) where ref <> '' do nothing;
      if found then
        update public.reward_wallets set
          stats_episodes = stats_episodes
            + case when p_kind = 'episode' then 1 else 0 end,
          stats_chapters = stats_chapters
            + case when p_kind = 'chapter' then 1 else 0 end
        where user_id = v_user;
      end if;
      return jsonb_build_object('earned', 0, 'capped', true,
        'balance', w.balance,
        'new_titles', to_jsonb(public.reward_unlock_titles(v_user)));
    end if;
    v_amount := least(v_amount, v_cap_room);
  end if;

  insert into public.reward_ledger (user_id, kind, amount, ref, day)
  values (v_user, p_kind, v_amount, v_ref, v_today)
  on conflict (user_id, kind, ref) where ref <> '' do nothing;
  if not found then
    return jsonb_build_object('earned', 0, 'duplicate', true,
      'balance', w.balance, 'new_titles', '[]'::jsonb);
  end if;

  if p_kind in ('episode','chapter') then
    update public.reward_daily set cap_used = cap_used + v_amount
      where user_id = v_user and day = v_today;
  end if;
  update public.reward_daily set
    episode_done = episode_done or p_kind = 'episode',
    chapter_done = chapter_done or p_kind = 'chapter',
    comment_done = comment_done or p_kind = 'comment'
    where user_id = v_user and day = v_today
    returning * into d;

  if d.episode_done and d.chapter_done and d.comment_done
     and not d.quest_bonus_done then
    insert into public.reward_ledger (user_id, kind, amount, ref, day)
    values (v_user, 'quest_bonus', 20, v_today::text, v_today)
    on conflict (user_id, kind, ref) where ref <> '' do nothing;
    if found then
      v_bonus := 20;
      update public.reward_daily set quest_bonus_done = true
        where user_id = v_user and day = v_today;
    end if;
  end if;

  update public.reward_wallets
    set stats_episodes = stats_episodes
          + case when p_kind = 'episode' then 1 else 0 end,
        stats_chapters = stats_chapters
          + case when p_kind = 'chapter' then 1 else 0 end,
        stats_completed = stats_completed
          + case when p_kind = 'complete' then 1 else 0 end,
        balance = balance + v_amount + v_bonus,
        lifetime_points = lifetime_points + v_amount + v_bonus,
        updated_at = now()
    where user_id = v_user returning balance into w.balance;

  v_new_titles := public.reward_unlock_titles(v_user);
  return jsonb_build_object(
    'earned', v_amount, 'quest_bonus', v_bonus, 'balance', w.balance,
    'streak_days', (select streak_days from public.reward_wallets
                     where user_id = v_user),
    'new_titles', to_jsonb(v_new_titles));
end $$;
revoke all on function public.rewards_earn(text, text) from public, anon;
grant execute on function public.rewards_earn(text, text) to authenticated;

notify pgrst, 'reload schema';
commit;
