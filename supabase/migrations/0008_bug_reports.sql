-- Anivio 0008: bug reports («زر إبلاغ»). File only, run it yourself in
-- the Supabase SQL editor. Safe to re-run (idempotent).
--
-- Until this is applied, the app cannot deliver reports: it queues them
-- on the device and tells the user honestly that they have not been
-- sent yet, retrying when the report screen opens again.
--
-- status lifecycle: 'new' -> 'verified' (confirmed real on review) or
-- 'rejected' / 'fixed'. DESIGN LINK (not implemented): a 'verified'
-- report is the future hook for widening the reporter's Mia usage
-- limit — reward logic reads status='verified'; nothing here grants it.
-- Only the service role / dashboard can change status: users get no
-- update policy, so nobody can verify their own report.

create table if not exists public.bug_reports (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 4 and 120),
  description text not null
    check (char_length(btrim(description)) between 10 and 4000),
  category text not null check (category in
    ('playback', 'reader', 'account', 'library', 'community', 'other')),
  -- Minimal technical context, attached only with the user's explicit
  -- consent in the form: app version, screen, platform/OS. No device
  -- identifiers. Null when consent was not given.
  tech_context jsonb,
  status text not null default 'new'
    check (status in ('new', 'verified', 'rejected', 'fixed')),
  created_at timestamptz not null default now()
);
create index if not exists bug_reports_user_idx
  on public.bug_reports (user_id, created_at desc);
create index if not exists bug_reports_status_idx
  on public.bug_reports (status, created_at desc);

alter table public.bug_reports enable row level security;
drop policy if exists br_select_own on public.bug_reports;
create policy br_select_own on public.bug_reports for select to authenticated
  using (user_id = auth.uid());
drop policy if exists br_insert_own on public.bug_reports;
create policy br_insert_own on public.bug_reports for insert to authenticated
  with check (user_id = auth.uid() and status = 'new');

revoke all on public.bug_reports from anon;
revoke all on public.bug_reports from authenticated;
grant select, insert on public.bug_reports to authenticated;

-- Anti-spam: at most 5 reports a day per user.
create or replace function public.limit_bug_reports() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.bug_reports
      where user_id = new.user_id
        and created_at > now() - interval '1 day') >= 5 then
    raise exception 'bug report limit';
  end if;
  return new;
end $$;
drop trigger if exists bug_reports_limit on public.bug_reports;
create trigger bug_reports_limit before insert on public.bug_reports
  for each row execute function public.limit_bug_reports();
