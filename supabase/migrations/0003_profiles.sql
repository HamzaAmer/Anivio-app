-- Anivio: several "who's watching" profiles per account. Written as a file, not run.
-- Safe to re-run. Requires 0001 and 0002. Nothing is deleted: existing rows move to a
-- default profile named "Me" for each user.

create table if not exists public.app_profiles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 30),
  avatar_key text not null default 'p01',
  avatar_url text check (avatar_url is null or avatar_url like 'https://%'),
  created_at timestamptz not null default now()
);
create index if not exists app_profiles_user_idx on public.app_profiles (user_id, created_at);

-- At most 6 profiles per account.
create or replace function public.limit_app_profiles() returns trigger
language plpgsql as $$
begin
  if (select count(*) from public.app_profiles where user_id = new.user_id) >= 6 then
    raise exception 'profile limit reached';
  end if;
  return new;
end $$;
drop trigger if exists app_profiles_limit on public.app_profiles;
create trigger app_profiles_limit before insert on public.app_profiles
  for each row execute function public.limit_app_profiles();

alter table public.app_profiles enable row level security;
drop policy if exists app_profiles_own on public.app_profiles;
create policy app_profiles_own on public.app_profiles for all to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
revoke all on public.app_profiles from anon;
grant select, insert, update, delete on public.app_profiles to authenticated;

-- A default profile for every existing account, and for each new sign-up.
insert into public.app_profiles (user_id, name)
select u.id, 'Me' from auth.users u
where not exists (select 1 from public.app_profiles p where p.user_id = u.id);

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', ''))
  on conflict (id) do nothing;
  insert into public.user_settings (user_id) values (new.id) on conflict do nothing;
  insert into public.app_profiles (user_id, name) values (new.id, 'Me');
  return new;
end $$;

-- Scope library, progress and settings to a profile.
alter table public.library_entries add column if not exists profile_id uuid references public.app_profiles (id) on delete cascade;
alter table public.progress add column if not exists profile_id uuid references public.app_profiles (id) on delete cascade;
alter table public.user_settings add column if not exists profile_id uuid references public.app_profiles (id) on delete cascade;

update public.library_entries l set profile_id = (
  select p.id from public.app_profiles p where p.user_id = l.user_id order by p.created_at limit 1)
where l.profile_id is null;
update public.progress g set profile_id = (
  select p.id from public.app_profiles p where p.user_id = g.user_id order by p.created_at limit 1)
where g.profile_id is null;
update public.user_settings s set profile_id = (
  select p.id from public.app_profiles p where p.user_id = s.user_id order by p.created_at limit 1)
where s.profile_id is null;

alter table public.library_entries alter column profile_id set not null;
alter table public.progress alter column profile_id set not null;

-- Keys: one row per profile and title.
alter table public.library_entries drop constraint if exists library_entries_pkey;
alter table public.library_entries add primary key (profile_id, media_id);
alter table public.progress drop constraint if exists progress_pkey;
alter table public.progress add primary key (profile_id, media_id);
-- user_settings keeps its user_id key for now; profile_id is optional there.

-- A row may only point at a profile of the same user.
create or replace function public.check_profile_owner() returns trigger
language plpgsql as $$
begin
  if new.profile_id is not null and not exists (
    select 1 from public.app_profiles p where p.id = new.profile_id and p.user_id = new.user_id) then
    raise exception 'profile does not belong to user';
  end if;
  return new;
end $$;
drop trigger if exists library_profile_owner on public.library_entries;
create trigger library_profile_owner before insert or update on public.library_entries
  for each row execute function public.check_profile_owner();
drop trigger if exists progress_profile_owner on public.progress;
create trigger progress_profile_owner before insert or update on public.progress
  for each row execute function public.check_profile_owner();
drop trigger if exists settings_profile_owner on public.user_settings;
create trigger settings_profile_owner before insert or update on public.user_settings
  for each row execute function public.check_profile_owner();
-- RLS from 0001 (auth.uid() = user_id) still applies unchanged.
