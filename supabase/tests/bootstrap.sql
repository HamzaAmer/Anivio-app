-- Minimal Supabase Auth contract for an isolated PostgreSQL test service.
create role anon;
create role authenticated;
create role service_role bypassrls;
create schema auth;
create table auth.users (
  id uuid primary key,
  raw_user_meta_data jsonb default '{}',
  email text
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
