-- Anivio: باب ميا اليومي — Mia's Daily Door.
-- Approved preview: anivio-mia-daily-preview (literal).
-- PREPARED LOCALLY ONLY — not applied. Apply after 0019 before any
-- test build that carries the door, otherwise the app shows an
-- honest unavailable state (no invented petals/streak). Safe to
-- re-run. Requires 0019 (reward_wallets / reward_ledger /
-- reward_titles / reward_ensure / reward_today).
--
-- Rules from the preview, enforced here on the server:
--   * Seven weekday doors (Africa/Tripoli day): Sat ليلة مشاهدة +10,
--     Sun فصل على ميا +5, Mon سؤال من ذاكرتك +5, Tue تحدي خفيف +8,
--     Wed توقّع الجاي +5, Thu اختيار ميا لك +5, Fri مواجهة +5.
--   * One completion per day; petals land in the 0019 ledger as
--     kind 'mia_door' (separate from the daily-login +15, which is
--     untouched). The phone never computes the amount.
--   * سلسلة الباب (door streak) is derived from door completions
--     only — distinct from the rewards login streak — with one
--     protected rest (skip) per Saturday→Friday week.
--   * Choice is stored (Mon answer, Wed prediction, Fri vote).
--   * Title «فاتح الأبواب» unlocks at 14 completed door days.

create table if not exists public.mia_daily_doors (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  kind text not null check (kind in
    ('watch_night','chapter','memory','challenge','prediction',
     'pick','versus')),
  status text not null check (status in ('skipped','completed')),
  choice text not null default '',
  work_ref text not null default '',
  petals integer not null default 0 check (petals >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, day)
);

alter table public.mia_daily_doors enable row level security;

drop policy if exists mia_daily_doors_own on public.mia_daily_doors;
create policy mia_daily_doors_own on public.mia_daily_doors
  for select to authenticated using (auth.uid() = user_id);

revoke all on public.mia_daily_doors from anon;
grant select on public.mia_daily_doors to authenticated;

-- Ledger learns the door kind. The inline check from 0019 is
-- auto-named reward_ledger_kind_check.
alter table public.reward_ledger
  drop constraint if exists reward_ledger_kind_check;
alter table public.reward_ledger
  add constraint reward_ledger_kind_check check (kind in
    ('episode','chapter','comment','login','quest_bonus','complete',
     'buy','mia_door'));

-- Weekday door spec, server-side. extract(dow): 0=Sun … 6=Sat.
create or replace function public.mia_door_spec(p_day date)
returns table (kind text, petals integer)
language sql immutable as $$
  select case extract(dow from p_day)::int
      when 6 then 'watch_night' when 0 then 'chapter'
      when 1 then 'memory'      when 2 then 'challenge'
      when 3 then 'prediction'  when 4 then 'pick'
      when 5 then 'versus' end,
    case extract(dow from p_day)::int
      when 6 then 10 when 2 then 8 else 5 end
$$;

-- Saturday→Friday week start for a day.
create or replace function public.mia_door_week_start(p_day date)
returns date language sql immutable as $$
  select p_day - ((extract(dow from p_day)::int + 1) % 7)
$$;

-- Door streak: consecutive completed days ending today (or
-- yesterday while today is still unopened), walking back over at
-- most one protected skip per Saturday→Friday week. A missing day
-- breaks it; a skip preserves it without incrementing it.
create or replace function public.mia_door_streak(p_user uuid, p_today date)
returns integer language plpgsql stable security definer
set search_path = public as $$
declare
  v_day date := p_today;
  v_status text;
  v_streak integer := 0;
  v_rest_weeks date[] := '{}';
  v_week date;
begin
  select status into v_status from public.mia_daily_doors
    where user_id = p_user and day = v_day;
  if v_status is null then
    v_day := v_day - 1; -- today still open: streak stands from yesterday
  end if;
  loop
    select status into v_status from public.mia_daily_doors
      where user_id = p_user and day = v_day;
    if v_status is null then
      exit;
    elsif v_status = 'completed' then
      v_streak := v_streak + 1;
    else -- skipped: protected once per week
      v_week := public.mia_door_week_start(v_day);
      if v_week = any (v_rest_weeks) then
        exit;
      end if;
      v_rest_weeks := v_rest_weeks || v_week;
    end if;
    v_day := v_day - 1;
    exit when v_day < p_today - 3660;
  end loop;
  return v_streak;
end $$;

create or replace function public.mia_daily_state()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_today date := public.reward_today();
  v_kind text;
  v_petals integer;
  d public.mia_daily_doors%rowtype;
  v_total integer;
  v_week_start date := public.mia_door_week_start(v_today);
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  perform public.reward_ensure(v_user);
  select kind, petals into v_kind, v_petals
    from public.mia_door_spec(v_today);
  select * into d from public.mia_daily_doors
    where user_id = v_user and day = v_today;
  select count(*) into v_total from public.mia_daily_doors
    where user_id = v_user and status = 'completed';

  return jsonb_build_object(
    'day', v_today,
    'kind', v_kind,
    'status', coalesce(d.status, 'unopened'),
    'choice', nullif(coalesce(d.choice, ''), ''),
    'petals_today', coalesce(d.petals, v_petals),
    'streak_days', public.mia_door_streak(v_user, v_today),
    'total_door_days', v_total,
    'balance', (select balance from public.reward_wallets
                 where user_id = v_user),
    'rest_available', not exists (
      select 1 from public.mia_daily_doors
      where user_id = v_user and status = 'skipped'
        and day >= v_week_start and day < v_week_start + 7),
    'title_unlocked', exists (
      select 1 from public.reward_titles
      where user_id = v_user and title_id = 'title_door_opener'),
    'week', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'weekday', extract(isodow from g.day)::int,
        'status', coalesce(r.status,
          case when g.day > v_today then 'future' else 'unopened' end)
      ) order by g.day), '[]'::jsonb)
      from generate_series(v_week_start, v_week_start + 6,
                           interval '1 day') as g(day)
      left join public.mia_daily_doors r
        on r.user_id = v_user and r.day = g.day::date)
  );
end $$;

create or replace function public.mia_daily_complete(
  p_choice text default '', p_work text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_today date := public.reward_today();
  v_kind text;
  v_petals integer;
  d public.mia_daily_doors%rowtype;
  v_total integer;
  v_new text[] := '{}';
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  perform public.reward_ensure(v_user);
  select kind, petals into v_kind, v_petals
    from public.mia_door_spec(v_today);

  select * into d from public.mia_daily_doors
    where user_id = v_user and day = v_today for update;
  if found and d.status = 'completed' then
    return jsonb_build_object(
      'earned', 0, 'duplicate', true, 'kind', v_kind,
      'streak_days', public.mia_door_streak(v_user, v_today),
      'new_titles', '[]'::jsonb);
  end if;

  insert into public.mia_daily_doors
    (user_id, day, kind, status, choice, work_ref, petals)
  values (v_user, v_today, v_kind, 'completed',
          left(coalesce(p_choice, ''), 200),
          left(coalesce(p_work, ''), 200), v_petals)
  on conflict (user_id, day) do update
    set status = 'completed', kind = excluded.kind,
        choice = excluded.choice, work_ref = excluded.work_ref,
        petals = excluded.petals, updated_at = now();

  -- Petals: one ledger row per day, deduped by ref.
  insert into public.reward_ledger (user_id, kind, amount, ref, day)
  values (v_user, 'mia_door', v_petals, 'mia_door:' || v_today::text,
          v_today)
  on conflict (user_id, kind, ref) where ref <> '' do nothing;
  if found then
    update public.reward_wallets
      set balance = balance + v_petals,
          lifetime_points = lifetime_points + v_petals,
          updated_at = now()
      where user_id = v_user;
  else
    v_petals := 0;
  end if;

  select count(*) into v_total from public.mia_daily_doors
    where user_id = v_user and status = 'completed';
  if v_total >= 14 then
    insert into public.reward_titles (user_id, title_id)
    values (v_user, 'title_door_opener') on conflict do nothing;
    if found then v_new := v_new || 'title_door_opener'; end if;
  end if;

  return jsonb_build_object(
    'earned', v_petals, 'kind', v_kind, 'day', v_today,
    'streak_days', public.mia_door_streak(v_user, v_today),
    'total_door_days', v_total,
    'balance', (select balance from public.reward_wallets
                 where user_id = v_user),
    'new_titles', to_jsonb(v_new));
end $$;

create or replace function public.mia_daily_skip()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_today date := public.reward_today();
  v_kind text;
  v_petals integer;
  d public.mia_daily_doors%rowtype;
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  perform public.reward_ensure(v_user);
  select kind, petals into v_kind, v_petals
    from public.mia_door_spec(v_today);
  select * into d from public.mia_daily_doors
    where user_id = v_user and day = v_today for update;
  if found then
    -- Already skipped or completed: the door stays as it is, and a
    -- skipped door can still be completed later today.
    return jsonb_build_object('status', d.status, 'kind', v_kind);
  end if;
  insert into public.mia_daily_doors (user_id, day, kind, status)
  values (v_user, v_today, v_kind, 'skipped');
  return jsonb_build_object(
    'status', 'skipped', 'kind', v_kind,
    'streak_days', public.mia_door_streak(v_user, v_today));
end $$;

revoke all on function public.mia_door_spec(date),
  public.mia_door_week_start(date),
  public.mia_door_streak(uuid, date),
  public.mia_daily_state(),
  public.mia_daily_complete(text, text),
  public.mia_daily_skip()
  from public, anon;
grant execute on function public.mia_daily_state(),
  public.mia_daily_complete(text, text),
  public.mia_daily_skip()
  to authenticated;
