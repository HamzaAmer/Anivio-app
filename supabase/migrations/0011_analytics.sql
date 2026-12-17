-- Anivio 0011: privacy aggregate user analytics.
-- Counters only: one row per day x country x platform x app version.
-- No user id, no device id, no IP address is stored anywhere here.
-- The app pings the backend once per install per day; the backend
-- (service-role key, server env only) increments via analytics_ping.
-- Direct table/RPC access for anon and authenticated is revoked:
-- only the backend service role can write or read aggregates, and
-- the owner summary endpoint gates who sees them. Idempotent.

create table if not exists public.analytics_daily (
  day date not null,
  country text not null default 'unknown',
  platform text not null default 'other',
  app_version text not null default 'unknown',
  active_pings bigint not null default 0,
  first_pings bigint not null default 0,
  primary key (day, country, platform, app_version)
);

alter table public.analytics_daily enable row level security;
revoke all on public.analytics_daily from anon, authenticated;
grant select, insert, update on public.analytics_daily to service_role;

create or replace function public.analytics_ping(
  p_country text,
  p_platform text,
  p_app_version text,
  p_first_seen boolean default false
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_country text := case
    when p_country ~ '^[A-Z]{2}$' and p_country not in ('XX', 'T1')
    then p_country else 'unknown' end;
  v_platform text := case
    when p_platform in ('ios', 'android', 'macos', 'windows',
                        'linux', 'web', 'other')
    then p_platform else 'other' end;
  v_version text := case
    when p_app_version ~ '^\d+\.\d+\.\d+(\+\d+)?$'
    then p_app_version else 'unknown' end;
begin
  insert into public.analytics_daily
    (day, country, platform, app_version, active_pings, first_pings)
  values
    ((now() at time zone 'utc')::date, v_country, v_platform, v_version,
     1, case when p_first_seen then 1 else 0 end)
  on conflict (day, country, platform, app_version) do update
    set active_pings = public.analytics_daily.active_pings + 1,
        first_pings = public.analytics_daily.first_pings
          + case when p_first_seen then 1 else 0 end;
end $$;

revoke all on function public.analytics_ping(text, text, text, boolean)
  from public, anon, authenticated;
grant execute on function public.analytics_ping(text, text, text, boolean)
  to service_role;

notify pgrst, 'reload schema';
