-- Anivio: work rooms + watch party (غرف الأعمال والمشاهدة الجماعية).
-- Safe to re-run. Requires 0001_init.sql (auth.users).
--
-- HOW TO APPLY (one paste): Supabase dashboard → SQL Editor → New query →
-- paste this whole file → Run. Until it is applied, the app shows an
-- honest "rooms are waiting on the server" state; nothing is faked.
--
-- Model: a room is hosted by one user for one work/episode. Members
-- join by the room code. The host broadcasts playback state
-- (playing + position + updated_at) on the room row; members poll it
-- and follow. Room chat lives in room_messages, pinned to the
-- episode the room is watching (room_messages.episode), so comments
-- for one episode never mix into the next. Only room members can
-- read or write the chat.

create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  host_id uuid not null references auth.users (id) on delete cascade,
  title text not null check (char_length(title) between 1 and 80),
  media_id integer,
  media_title text not null default '',
  episode integer not null default 1 check (episode >= 1),
  code text not null unique check (char_length(code) between 4 and 12),
  playing boolean not null default false,
  position_seconds integer not null default 0 check (position_seconds >= 0),
  playback_updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index if not exists rooms_created_idx on public.rooms (created_at desc);
create index if not exists rooms_code_idx on public.rooms (code);

create table if not exists public.room_members (
  room_id uuid not null references public.rooms (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  display_name text not null default '',
  joined_at timestamptz not null default now(),
  primary key (room_id, user_id)
);

create table if not exists public.room_messages (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  author_name text not null default '',
  episode integer not null default 1 check (episode >= 1),
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);
-- If an earlier draft of this file was pasted, add the column too.
alter table public.room_messages
  add column if not exists episode integer not null default 1
  check (episode >= 1);
create index if not exists room_messages_room_idx
  on public.room_messages (room_id, episode, created_at);

alter table public.rooms enable row level security;
alter table public.room_members enable row level security;
alter table public.room_messages enable row level security;

-- Signed-in users see rooms and who is in them; only the host creates
-- or updates (playback broadcast) or deletes a room.
drop policy if exists rooms_read on public.rooms;
create policy rooms_read on public.rooms
  for select to authenticated using (true);
drop policy if exists rooms_insert on public.rooms;
create policy rooms_insert on public.rooms
  for insert to authenticated with check (auth.uid() = host_id);
drop policy if exists rooms_update on public.rooms;
create policy rooms_update on public.rooms
  for update to authenticated
  using (auth.uid() = host_id) with check (auth.uid() = host_id);
drop policy if exists rooms_delete on public.rooms;
create policy rooms_delete on public.rooms
  for delete to authenticated using (auth.uid() = host_id);

drop policy if exists room_members_read on public.room_members;
create policy room_members_read on public.room_members
  for select to authenticated using (true);
drop policy if exists room_members_insert on public.room_members;
create policy room_members_insert on public.room_members
  for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists room_members_delete on public.room_members;
create policy room_members_delete on public.room_members
  for delete to authenticated using (auth.uid() = user_id);

drop policy if exists room_messages_read on public.room_messages;
create policy room_messages_read on public.room_messages
  for select to authenticated using (
    exists (
      select 1 from public.room_members m
      where m.room_id = room_messages.room_id and m.user_id = auth.uid()
    )
  );
drop policy if exists room_messages_insert on public.room_messages;
create policy room_messages_insert on public.room_messages
  for insert to authenticated with check (
    auth.uid() = user_id
    and exists (
      select 1 from public.room_members m
      where m.room_id = room_messages.room_id and m.user_id = auth.uid()
    )
  );
drop policy if exists room_messages_delete on public.room_messages;
create policy room_messages_delete on public.room_messages
  for delete to authenticated using (auth.uid() = user_id);

revoke all on public.rooms, public.room_members, public.room_messages from anon;
grant select, insert, update, delete on public.rooms to authenticated;
grant select, insert, delete on public.room_members, public.room_messages
  to authenticated;
