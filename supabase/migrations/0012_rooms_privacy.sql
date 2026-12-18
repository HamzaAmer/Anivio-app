-- Anivio: watch-room privacy. The creator chooses public or
-- private; private rooms are reachable only by code and are never
-- listed for outsiders (the app filters the list, and private
-- codes carry a PRV prefix so they stay unlisted even before this
-- migration is applied). Safe to re-run.
alter table public.rooms
  add column if not exists is_public boolean not null default true;

-- Rooms created privately before this migration (PRV code prefix).
update public.rooms set is_public = false where code like 'PRV%';

create index if not exists rooms_public_created_idx
  on public.rooms (is_public, created_at desc);

notify pgrst, 'reload schema';
