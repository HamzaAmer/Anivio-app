-- Anivio: profiles, library, progress, settings. Written as a file, not run.
-- Apply with the Supabase CLI (`supabase db push`) after review.
-- The app only ever uses the anon key; every table is protected by RLS.

create extension if not exists pgcrypto;

create or replace function public.set_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

-- Profiles: one row per auth user.
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null default '',
  avatar_url text,
  locale text not null default 'ar' check (locale in ('ar', 'en')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Library: one row per user and title. media_id is the AniList id, or a
-- negative MAL id when the title came from Jikan.
create table if not exists public.library_entries (
  user_id uuid not null references auth.users (id) on delete cascade,
  media_id integer not null,
  media_type text not null check (media_type in ('ANIME', 'MANGA')),
  title text not null,
  cover_url text,
  status text not null default 'planned'
    check (status in ('watching', 'reading', 'completed', 'planned', 'dropped')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, media_id)
);

-- Progress: last episode watched or chapter read per title.
create table if not exists public.progress (
  user_id uuid not null references auth.users (id) on delete cascade,
  media_id integer not null,
  kind text not null check (kind in ('episode', 'chapter')),
  position text not null,          -- episode number or chapter number
  chapter_id text,                 -- MangaDex chapter id when kind = 'chapter'
  updated_at timestamptz not null default now(),
  primary key (user_id, media_id)
);

-- Settings: small JSON blob (theme, language, reader options).
create table if not exists public.user_settings (
  user_id uuid primary key references auth.users (id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

drop trigger if exists profiles_updated on public.profiles;
create trigger profiles_updated before update on public.profiles
  for each row execute function public.set_updated_at();
drop trigger if exists library_updated on public.library_entries;
create trigger library_updated before update on public.library_entries
  for each row execute function public.set_updated_at();
drop trigger if exists progress_updated on public.progress;
create trigger progress_updated before update on public.progress
  for each row execute function public.set_updated_at();
drop trigger if exists settings_updated on public.user_settings;
create trigger settings_updated before update on public.user_settings
  for each row execute function public.set_updated_at();

-- Create a profile row when a user signs up.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', ''));
  insert into public.user_settings (user_id) values (new.id);
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- Row level security: a user reads and writes only their own rows.
alter table public.profiles enable row level security;
alter table public.library_entries enable row level security;
alter table public.progress enable row level security;
alter table public.user_settings enable row level security;

drop policy if exists profiles_select_own on public.profiles;
create policy profiles_select_own on public.profiles
  for select using (auth.uid() = id);
drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own on public.profiles
  for update using (auth.uid() = id) with check (auth.uid() = id);

drop policy if exists library_all_own on public.library_entries;
create policy library_all_own on public.library_entries
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists progress_all_own on public.progress;
create policy progress_all_own on public.progress
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists settings_all_own on public.user_settings;
create policy settings_all_own on public.user_settings
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- No policies for anon: signed-out clients can read and write nothing.
revoke all on public.profiles, public.library_entries, public.progress, public.user_settings from anon;
grant select, insert, update, delete on public.library_entries, public.progress, public.user_settings to authenticated;
grant select, update on public.profiles to authenticated;
