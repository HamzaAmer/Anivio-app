-- Anivio: repair work rooms / watch party on a database where an
-- earlier rooms draft was pasted before 0007_rooms.sql.
--
-- Why this exists: 0007 creates its tables with
-- `create table if not exists`, so on a database that already had
-- the draft tables (rooms(id, anime_id not null, title, created_at),
-- room_members(..., author_name, episode), room_messages without
-- episode) applying 0007 changed almost nothing: the app then asked
-- PostgREST for host_id/code/playing/… columns that do not exist,
-- and read the failure as "rooms are waiting for server activation"
-- even though the migration had been applied. This file is the
-- idempotent repair: it adds every missing column, relaxes the
-- legacy not-null, restores the foreign keys, policies and grants
-- the app actually uses, and reloads the PostgREST schema cache.
-- Safe to re-run; on a fresh database (0007 applied cleanly) it is
-- effectively a no-op. Existing rows are kept.
--
-- HOW TO APPLY (one paste): Supabase dashboard → SQL Editor →
-- New query → paste this whole file → Run. Expect "Success".

-- 1. Tables (fresh-database shape; no-op when they already exist).
create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  host_id uuid references auth.users (id) on delete cascade,
  title text not null default '',
  media_id integer,
  media_title text not null default '',
  episode integer not null default 1,
  code text unique,
  playing boolean not null default false,
  position_seconds integer not null default 0,
  playback_updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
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
  episode integer not null default 1,
  body text not null,
  created_at timestamptz not null default now()
);

-- 2. Every column the app reads/writes, added when a draft table
--    predates it.
alter table public.rooms
  add column if not exists host_id uuid,
  add column if not exists media_id integer,
  add column if not exists media_title text not null default '',
  add column if not exists episode integer not null default 1,
  add column if not exists code text,
  add column if not exists playing boolean not null default false,
  add column if not exists position_seconds integer not null default 0,
  add column if not exists playback_updated_at timestamptz not null default now(),
  add column if not exists created_at timestamptz not null default now();
alter table public.room_members
  add column if not exists display_name text not null default '',
  add column if not exists joined_at timestamptz not null default now();
alter table public.room_messages
  add column if not exists author_name text not null default '',
  add column if not exists episode integer not null default 1,
  add column if not exists created_at timestamptz not null default now();

-- 3. Legacy draft columns must not block new rooms: the draft's
--    rooms.anime_id was `int not null` with no default, so every
--    insert from the app (which sends media_id, not anime_id)
--    violated not-null. Relax it; the column itself is kept.
do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'rooms'
      and column_name = 'anime_id'
  ) then
    alter table public.rooms alter column anime_id drop not null;
  end if;
  -- Carry the draft's member display name over when present.
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'room_members'
      and column_name = 'author_name'
  ) then
    update public.room_members
      set display_name = author_name
      where display_name = '' and author_name <> '';
  end if;
end $$;

-- 4. Defaults the app relies on when it omits a column.
alter table public.rooms
  alter column media_title set default '',
  alter column episode set default 1,
  alter column playing set default false,
  alter column position_seconds set default 0,
  alter column playback_updated_at set default now(),
  alter column created_at set default now();
alter table public.room_members
  alter column display_name set default '',
  alter column joined_at set default now();
alter table public.room_messages
  alter column author_name set default '',
  alter column episode set default 1,
  alter column created_at set default now();

-- 5. Room codes for rows that predate the column, then the unique
--    index the join-by-code lookup and collision retry rely on.
update public.rooms
  set code = upper(substr(md5(random()::text || id::text), 1, 8))
  where code is null;
create unique index if not exists rooms_code_uidx on public.rooms (code);
create index if not exists rooms_created_idx
  on public.rooms (created_at desc);
create index if not exists room_members_room_idx
  on public.room_members (room_id, joined_at);
create index if not exists room_messages_room_idx
  on public.room_messages (room_id, episode, created_at);

-- 5b. Primary keys when a draft table lacks them (joining upserts
--     ON CONFLICT (room_id, user_id), which needs that key).
delete from public.room_members a
  using public.room_members b
  where a.room_id = b.room_id and a.user_id = b.user_id
    and a.ctid > b.ctid;
do $$
begin
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.rooms'::regclass
                   and contype = 'p') then
    alter table public.rooms add primary key (id);
  end if;
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.room_members'::regclass
                   and contype = 'p') then
    alter table public.room_members
      add primary key (room_id, user_id);
  end if;
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.room_messages'::regclass
                   and contype = 'p') then
    alter table public.room_messages add primary key (id);
  end if;
end $$;

-- 6. Foreign keys (the members embed in the app's room query is a
--    PostgREST relationship and needs the room_members → rooms key).
--    NOT VALID so legacy orphan rows cannot abort the repair; new
--    rows are still checked.
do $$
begin
  if not exists (select 1 from pg_constraint
                 where conname = 'rooms_host_id_fkey'
                   and conrelid = 'public.rooms'::regclass) then
    alter table public.rooms
      add constraint rooms_host_id_fkey
      foreign key (host_id) references auth.users (id)
      on delete cascade not valid;
  end if;
  if not exists (select 1 from pg_constraint
                 where conname = 'room_members_room_id_fkey'
                   and conrelid = 'public.room_members'::regclass) then
    alter table public.room_members
      add constraint room_members_room_id_fkey
      foreign key (room_id) references public.rooms (id)
      on delete cascade not valid;
  end if;
  if not exists (select 1 from pg_constraint
                 where conname = 'room_members_user_id_fkey'
                   and conrelid = 'public.room_members'::regclass) then
    alter table public.room_members
      add constraint room_members_user_id_fkey
      foreign key (user_id) references auth.users (id)
      on delete cascade not valid;
  end if;
  if not exists (select 1 from pg_constraint
                 where conname = 'room_messages_room_id_fkey'
                   and conrelid = 'public.room_messages'::regclass) then
    alter table public.room_messages
      add constraint room_messages_room_id_fkey
      foreign key (room_id) references public.rooms (id)
      on delete cascade not valid;
  end if;
  if not exists (select 1 from pg_constraint
                 where conname = 'room_messages_user_id_fkey'
                   and conrelid = 'public.room_messages'::regclass) then
    alter table public.room_messages
      add constraint room_messages_user_id_fkey
      foreign key (user_id) references auth.users (id)
      on delete cascade not valid;
  end if;
end $$;

-- 7. Row level security + policies. room_members gets an UPDATE
--    policy too: joining is an upsert (INSERT … ON CONFLICT DO
--    UPDATE), which 0007's policy set refused.
alter table public.rooms enable row level security;
alter table public.room_members enable row level security;
alter table public.room_messages enable row level security;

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
drop policy if exists room_members_update on public.room_members;
create policy room_members_update on public.room_members
  for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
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

-- 8. Grants matching the policies (0007 missed UPDATE on
--    room_members, and the draft missed UPDATE/DELETE on rooms,
--    which the host playback broadcast needs).
revoke all on public.rooms, public.room_members, public.room_messages
  from anon;
grant select, insert, update, delete on public.rooms to authenticated;
grant select, insert, update, delete on public.room_members
  to authenticated;
grant select, insert, delete on public.room_messages to authenticated;

-- 9. Make PostgREST see the repaired schema immediately instead of
--    answering from its stale cache.
notify pgrst, 'reload schema';
