-- Minimal Supabase Auth contract for an isolated PostgreSQL test service.
create role anon;
create role authenticated;
create role service_role bypassrls;
create schema auth;
create table auth.users (
  id uuid primary key,
  raw_user_meta_data jsonb default '{}',
  email text,
  email_confirmed_at timestamptz
);
create table auth.sessions (
  id uuid primary key,
  user_id uuid references auth.users on delete cascade,
  created_at timestamptz default now()
);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
create function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb
$$;
grant usage on schema public, auth to authenticated, anon, service_role;
grant execute on function auth.uid(), auth.jwt() to authenticated, anon, service_role;

-- Simulate a pre-existing endpoint used by installed older clients.
create function public.delete_account() returns text language sql as $$
  select 'legacy-account-contract'
$$;

-- Minimal Supabase Storage contract (migration 0018/0027): buckets,
-- objects with row level security, and foldername(). Public-bucket
-- file serving is a Storage API behaviour, not modelled here.
create schema storage;
create table storage.buckets (
  id text primary key,
  name text not null,
  public boolean not null default false,
  file_size_limit bigint,
  allowed_mime_types text[]
);
create table storage.objects (
  id uuid primary key default
    (md5(random()::text || clock_timestamp()::text)::uuid),
  bucket_id text references storage.buckets (id),
  name text,
  owner uuid,
  metadata jsonb,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  unique (bucket_id, name)
);
alter table storage.objects enable row level security;
create function storage.foldername(name text) returns text[]
language sql immutable as $$
  select (string_to_array(name, '/'))[1:greatest(
    array_length(string_to_array(name, '/'), 1) - 1, 0)]
$$;
grant usage on schema storage to authenticated, anon, service_role;
grant select on storage.buckets to authenticated, anon, service_role;
grant select, insert, update, delete on storage.objects
  to authenticated, service_role;
grant select on storage.objects to anon;
grant execute on function storage.foldername(text)
  to authenticated, anon, service_role;
