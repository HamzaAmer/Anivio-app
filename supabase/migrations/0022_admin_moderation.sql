-- Anivio 0022: owner admin moderation.
-- Hamza's account is seeded by email below; authority lives in
-- public.admin_users (never in a client flag or email claim), so
-- changing an email address cannot grant or move admin rights.
-- Admins can delete any room / post / reply / episode-or-chapter
-- comment / room message, mute a user from social writing for a
-- chosen duration, ban them from social writing until lifted, and
-- lift either state. Enforcement is server-side (triggers + RPC
-- checks), so a modified client cannot post while muted/banned.
-- Safe to re-run. Requires 0002, 0005, 0006, 0007/0010, 0015, 0021.

begin;

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.user_moderation (
  user_id uuid primary key references auth.users (id) on delete cascade,
  muted_until timestamptz,
  banned_at timestamptz,
  reason text not null default '' check (char_length(reason) <= 500),
  updated_by uuid references auth.users (id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists public.admin_actions (
  id uuid primary key default gen_random_uuid(),
  admin_id uuid references auth.users (id) on delete set null,
  action text not null check (char_length(action) between 1 and 60),
  target_type text not null check (char_length(target_type) between 1 and 40),
  target_id text not null default '',
  target_user_id uuid references auth.users (id) on delete set null,
  detail text not null default '' check (char_length(detail) <= 1000),
  created_at timestamptz not null default now()
);
create index if not exists admin_actions_created_idx
  on public.admin_actions (created_at desc);

alter table public.admin_users enable row level security;
alter table public.user_moderation enable row level security;
alter table public.admin_actions enable row level security;
revoke all on public.admin_users, public.user_moderation,
  public.admin_actions from public, anon, authenticated;

-- Seed the owner, confirmed accounts only: an unconfirmed
-- pre-registration with this address must never become admin.
-- If the account does not exist yet, this inserts nothing
-- (verify the row after applying live).
insert into public.admin_users (user_id)
select id from auth.users
where lower(email) = 'hamza2183amer@gmail.com'
  and email_confirmed_at is not null
on conflict (user_id) do nothing;

create or replace function public.is_admin_user(p_user uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_user is not null and exists (
    select 1 from public.admin_users a where a.user_id = p_user
  );
$$;
revoke all on function public.is_admin_user(uuid)
  from public, anon, authenticated;

create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$ select public.is_admin_user(auth.uid()) $$;
revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

-- Own status for the client: whether to show admin controls, and
-- (for a moderated user) their own mute/ban state.
create or replace function public.admin_status()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'is_admin', public.is_admin_user(auth.uid()),
    'muted_until', (
      select m.muted_until from public.user_moderation m
      where m.user_id = auth.uid() and m.muted_until > now()
    ),
    'banned', exists (
      select 1 from public.user_moderation m
      where m.user_id = auth.uid() and m.banned_at is not null
    )
  );
$$;
revoke all on function public.admin_status() from public, anon;
grant execute on function public.admin_status() to authenticated;

create or replace function public.require_admin()
returns uuid
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin_user(auth.uid()) then
    raise exception 'admin_required' using errcode = '42501';
  end if;
  return auth.uid();
end $$;
revoke all on function public.require_admin()
  from public, anon, authenticated;

-- Social-writing gate. Mute and ban both stop posts, replies,
-- episode/chapter comments, room messages and DMs; ban also stops
-- opening rooms. Admins are never gated (and cannot be moderated).
create or replace function public.moderation_gate() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid;
  v_muted_until timestamptz;
  v_banned_at timestamptz;
begin
  -- if/elsif, not CASE: CASE resolves every branch's field against
  -- the firing table and errors where one is missing (0027 fix;
  -- kept here so re-running this file cannot restore the bug).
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

drop trigger if exists posts_moderation_gate on public.posts;
create trigger posts_moderation_gate before insert on public.posts
  for each row execute function public.moderation_gate();
drop trigger if exists replies_moderation_gate on public.replies;
create trigger replies_moderation_gate before insert on public.replies
  for each row execute function public.moderation_gate();
drop trigger if exists episode_comments_moderation_gate
  on public.episode_comments;
create trigger episode_comments_moderation_gate
  before insert on public.episode_comments
  for each row execute function public.moderation_gate();
drop trigger if exists room_messages_moderation_gate
  on public.room_messages;
create trigger room_messages_moderation_gate
  before insert on public.room_messages
  for each row execute function public.moderation_gate();
drop trigger if exists rooms_moderation_gate on public.rooms;
create trigger rooms_moderation_gate before insert on public.rooms
  for each row execute function public.moderation_gate();
drop trigger if exists dm_messages_moderation_gate
  on public.dm_messages;
create trigger dm_messages_moderation_gate
  before insert on public.dm_messages
  for each row execute function public.moderation_gate();

-- Delete any room or comment-like row. Kinds: room, post, reply,
-- episode_comment, room_message. Cascades remove children
-- (members/messages of a room, replies of a post, child comments).
create or replace function public.admin_delete_content(
  p_kind text,
  p_id uuid
) returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_admin uuid := public.require_admin();
  v_author uuid;
  v_detail text := '';
  v_deleted integer := 0;
begin
  if p_kind = 'room' then
    select host_id, title into v_author, v_detail
    from public.rooms where id = p_id;
    delete from public.rooms where id = p_id;
  elsif p_kind = 'post' then
    select user_id, left(body, 300) into v_author, v_detail
    from public.posts where id = p_id;
    delete from public.posts where id = p_id;
  elsif p_kind = 'reply' then
    select user_id, left(body, 300) into v_author, v_detail
    from public.replies where id = p_id;
    delete from public.replies where id = p_id;
  elsif p_kind = 'episode_comment' then
    select user_id, left(body, 300) into v_author, v_detail
    from public.episode_comments where id = p_id;
    delete from public.episode_comments where id = p_id;
  elsif p_kind = 'room_message' then
    select user_id, left(body, 300) into v_author, v_detail
    from public.room_messages where id = p_id;
    delete from public.room_messages where id = p_id;
  else
    raise exception 'bad_kind';
  end if;
  get diagnostics v_deleted = row_count;
  if v_deleted = 0 then
    return false;
  end if;
  insert into public.admin_actions
    (admin_id, action, target_type, target_id, target_user_id, detail)
  values
    (v_admin, 'delete', p_kind, p_id::text, v_author,
     coalesce(v_detail, ''));
  return true;
end $$;
revoke all on function public.admin_delete_content(text, uuid)
  from public, anon;
grant execute on function public.admin_delete_content(text, uuid)
  to authenticated;

-- Current moderation state of one user (admin only), so the sheet
-- can offer lift actions instead of guessing.
create or replace function public.admin_user_moderation(p_user uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_muted_until timestamptz;
  v_banned_at timestamptz;
begin
  perform public.require_admin();
  select muted_until, banned_at into v_muted_until, v_banned_at
  from public.user_moderation where user_id = p_user;
  return jsonb_build_object(
    'muted_until',
      case when v_muted_until > now() then v_muted_until end,
    'banned', v_banned_at is not null
  );
end $$;
revoke all on function public.admin_user_moderation(uuid)
  from public, anon;
grant execute on function public.admin_user_moderation(uuid)
  to authenticated;

-- Mute / ban / lift. p_action: mute (p_hours 1..8760), ban,
-- unmute, unban, clear. The target is notified in-app.
create or replace function public.admin_moderate_user(
  p_user uuid,
  p_action text,
  p_hours integer default null,
  p_reason text default ''
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_admin uuid := public.require_admin();
  v_reason text := left(coalesce(p_reason, ''), 500);
  v_notice text;
begin
  if p_user is null or not exists (
    select 1 from auth.users u where u.id = p_user
  ) then
    raise exception 'user_not_found';
  end if;
  if p_user = v_admin or public.is_admin_user(p_user) then
    raise exception 'cannot_moderate_admin' using errcode = '42501';
  end if;

  if p_action = 'mute' then
    if p_hours is null or p_hours < 1 or p_hours > 8760 then
      raise exception 'bad_hours';
    end if;
    insert into public.user_moderation
      (user_id, muted_until, reason, updated_by, updated_at)
    values (p_user, now() + make_interval(hours => p_hours),
            v_reason, v_admin, now())
    on conflict (user_id) do update
      set muted_until = excluded.muted_until,
          reason = excluded.reason,
          updated_by = excluded.updated_by,
          updated_at = now();
    v_notice := 'تم كتمك من التعليقات مؤقتاً من إدارة Anivio.';
  elsif p_action = 'ban' then
    insert into public.user_moderation
      (user_id, banned_at, reason, updated_by, updated_at)
    values (p_user, now(), v_reason, v_admin, now())
    on conflict (user_id) do update
      set banned_at = coalesce(public.user_moderation.banned_at, now()),
          reason = excluded.reason,
          updated_by = excluded.updated_by,
          updated_at = now();
    v_notice := 'تم حظرك من التعليقات من إدارة Anivio.';
  elsif p_action = 'unmute' then
    update public.user_moderation
      set muted_until = null, updated_by = v_admin, updated_at = now()
      where user_id = p_user;
    v_notice := 'انتهى كتمك، تقدر تعلّق من جديد.';
  elsif p_action = 'unban' then
    update public.user_moderation
      set banned_at = null, updated_by = v_admin, updated_at = now()
      where user_id = p_user;
    v_notice := 'انرفع الحظر عنك، تقدر تعلّق من جديد.';
  elsif p_action = 'clear' then
    delete from public.user_moderation where user_id = p_user;
    v_notice := 'انرفعت عنك كل القيود، تقدر تعلّق من جديد.';
  else
    raise exception 'bad_action';
  end if;

  insert into public.admin_actions
    (admin_id, action, target_type, target_id, target_user_id, detail)
  values (v_admin, p_action, 'user', p_user::text, p_user, v_reason);
  insert into public.notifications (user_id, kind, title)
  values (p_user, 'system', v_notice);

  return public.admin_user_moderation(p_user);
end $$;
revoke all on function public.admin_moderate_user(uuid, text, integer, text)
  from public, anon;
grant execute on function public.admin_moderate_user(uuid, text, integer, text)
  to authenticated;

-- RLS: admin reads/deletes alongside the existing owner rules, so
-- the app's normal lists and delete paths work for the admin too
-- (including private rooms, which only the admin can now list).
drop policy if exists rooms_read on public.rooms;
create policy rooms_read on public.rooms for select to authenticated
  using (public.is_admin() or public.can_access_room(id));
drop policy if exists rooms_delete on public.rooms;
create policy rooms_delete on public.rooms for delete to authenticated
  using (host_id = auth.uid() or public.is_admin());

drop policy if exists room_members_read on public.room_members;
create policy room_members_read on public.room_members
  for select to authenticated
  using (public.is_admin() or public.can_access_room(room_id));
-- After 0027 chat is member-only; re-running this file must not
-- reopen public-room chat to non-members.
do $guard$
begin
  drop policy if exists room_messages_read on public.room_messages;
  if exists (select 1 from pg_proc p
             join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public'
               and p.proname = 'can_use_room_chat') then
    execute 'create policy room_messages_read on public.room_messages '
      || 'for select to authenticated '
      || 'using (public.is_admin() or public.can_use_room_chat(room_id))';
  else
    execute 'create policy room_messages_read on public.room_messages '
      || 'for select to authenticated '
      || 'using (public.is_admin() or public.can_access_room(room_id))';
  end if;
end $guard$;
drop policy if exists room_messages_delete on public.room_messages;
create policy room_messages_delete on public.room_messages
  for delete to authenticated
  using (user_id = auth.uid() or public.is_admin());
grant delete on public.room_messages to authenticated;

drop policy if exists posts_delete on public.posts;
create policy posts_delete on public.posts for delete to authenticated
  using (auth.uid() = user_id or public.is_admin());
drop policy if exists replies_delete on public.replies;
create policy replies_delete on public.replies for delete to authenticated
  using (auth.uid() = user_id or public.is_admin());
drop policy if exists ec_delete on public.episode_comments;
create policy ec_delete on public.episode_comments
  for delete to authenticated
  using (user_id = auth.uid() or public.is_admin());
drop policy if exists ec_select on public.episode_comments;
create policy ec_select on public.episode_comments
  for select to authenticated
  using (public.is_admin()
         or not public.dm_blocked(auth.uid(), user_id));

notify pgrst, 'reload schema';
commit;
