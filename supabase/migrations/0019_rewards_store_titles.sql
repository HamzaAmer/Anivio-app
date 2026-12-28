-- Anivio: بتلات ساكورا — store, titles, leaderboards.
-- Approved preview: anivio-store-titles-preview (literal).
-- PREPARED LOCALLY ONLY — not applied. Apply before any test build
-- that carries the store, otherwise the app shows an honest
-- unavailable state. Safe to re-run. Requires 0001/0002/0006.
--
-- Rules from the preview, enforced here on the server:
--   * Petals are earned only: episode +10, chapter +8, comment +5,
--     daily login +15, all three daily quests +20, completed work +50.
--   * Daily cap 60 from episodes+chapters only.
--   * Balance is a ledger; the phone never computes it.
--   * Spending never lowers leaderboard points (points = earned).
--   * Titles unlock from real stats; weekly #1 keeps أسطورة الموسم.
--   * Streak: one freeze day per week (preview default decision).

create table if not exists public.reward_wallets (
  user_id uuid primary key references auth.users (id) on delete cascade,
  balance integer not null default 0 check (balance >= 0),
  lifetime_points integer not null default 0 check (lifetime_points >= 0),
  streak_days integer not null default 0 check (streak_days >= 0),
  last_active_day date,
  freeze_week date,
  stats_episodes integer not null default 0 check (stats_episodes >= 0),
  stats_chapters integer not null default 0 check (stats_chapters >= 0),
  stats_completed integer not null default 0 check (stats_completed >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.reward_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in
    ('episode','chapter','comment','login','quest_bonus','complete','buy')),
  amount integer not null,
  ref text not null default '',
  day date not null,
  created_at timestamptz not null default now()
);
create unique index if not exists reward_ledger_once_idx
  on public.reward_ledger (user_id, kind, ref) where ref <> '';
create index if not exists reward_ledger_user_day_idx
  on public.reward_ledger (user_id, day);
create index if not exists reward_ledger_day_idx
  on public.reward_ledger (day) where amount > 0;

create table if not exists public.reward_daily (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  episode_done boolean not null default false,
  chapter_done boolean not null default false,
  comment_done boolean not null default false,
  quest_bonus_done boolean not null default false,
  login_done boolean not null default false,
  cap_used integer not null default 0 check (cap_used between 0 and 60),
  primary key (user_id, day)
);

create table if not exists public.reward_inventory (
  user_id uuid not null references auth.users (id) on delete cascade,
  item_id text not null,
  acquired_at timestamptz not null default now(),
  primary key (user_id, item_id)
);

create table if not exists public.reward_equipped (
  user_id uuid primary key references auth.users (id) on delete cascade,
  frame text,
  name_color text,
  background text,
  companion text,
  mia_motion text not null default 'mia_calm',
  title_id text not null default 'title_beginning'
);

create table if not exists public.reward_titles (
  user_id uuid not null references auth.users (id) on delete cascade,
  title_id text not null,
  unlocked_at timestamptz not null default now(),
  primary key (user_id, title_id)
);

alter table public.reward_wallets enable row level security;
alter table public.reward_ledger enable row level security;
alter table public.reward_daily enable row level security;
alter table public.reward_inventory enable row level security;
alter table public.reward_equipped enable row level security;
alter table public.reward_titles enable row level security;

-- Own rows readable; every write goes through the RPCs below.
drop policy if exists reward_wallets_own on public.reward_wallets;
create policy reward_wallets_own on public.reward_wallets
  for select to authenticated using (auth.uid() = user_id);
drop policy if exists reward_ledger_own on public.reward_ledger;
create policy reward_ledger_own on public.reward_ledger
  for select to authenticated using (auth.uid() = user_id);
drop policy if exists reward_daily_own on public.reward_daily;
create policy reward_daily_own on public.reward_daily
  for select to authenticated using (auth.uid() = user_id);
drop policy if exists reward_inventory_own on public.reward_inventory;
create policy reward_inventory_own on public.reward_inventory
  for select to authenticated using (auth.uid() = user_id);
drop policy if exists reward_equipped_own on public.reward_equipped;
create policy reward_equipped_own on public.reward_equipped
  for select to authenticated using (auth.uid() = user_id);
drop policy if exists reward_titles_own on public.reward_titles;
create policy reward_titles_own on public.reward_titles
  for select to authenticated using (auth.uid() = user_id);

revoke all on public.reward_wallets, public.reward_ledger,
  public.reward_daily, public.reward_inventory, public.reward_equipped,
  public.reward_titles from anon;
grant select on public.reward_wallets, public.reward_ledger,
  public.reward_daily, public.reward_inventory, public.reward_equipped,
  public.reward_titles to authenticated;

-- Catalog: the single server copy of preview prices. The Dart catalog
-- mirrors this; a test compares the two.
create or replace function public.reward_catalog()
returns table (item_id text, category text, price integer)
language sql immutable as $$
  select * from (values
    ('frame_sakura','frame',200),
    ('frame_gold','frame',450),
    ('frame_ice','frame',300),
    ('frame_winter','frame',1000),
    ('name_crimson','name_color',150),
    ('name_gold','name_color',300),
    ('name_sky','name_color',150),
    ('name_violet','name_color',200),
    ('bg_sakura_night','background',250),
    ('bg_ocean','background',250),
    ('bg_pink_dawn','background',400),
    ('companion_kai','companion',800),
    ('companion_yuna','companion',800),
    ('companion_ren','companion',800),
    ('companion_saki','companion',800),
    ('companion_taro','companion',800),
    ('companion_mika','companion',800),
    ('companion_haru','companion',800),
    ('companion_noa','companion',800),
    ('companion_layla','companion',800),
    ('companion_jin','companion',800),
    ('companion_aya','companion',800),
    ('companion_kuro','companion',800),
    ('mia_calm','mia_motion',0),
    ('mia_jump','mia_motion',300),
    ('mia_spin','mia_motion',450),
    ('mia_sleepy','mia_motion',300)
  ) as t(item_id, category, price)
$$;

create or replace function public.reward_today()
returns date language sql stable as $$
  select (now() at time zone 'Africa/Tripoli')::date
$$;

create or replace function public.reward_ensure(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.reward_wallets (user_id) values (p_user)
    on conflict (user_id) do nothing;
  insert into public.reward_equipped (user_id) values (p_user)
    on conflict (user_id) do nothing;
  insert into public.reward_inventory (user_id, item_id)
    values (p_user, 'mia_calm') on conflict do nothing;
  insert into public.reward_titles (user_id, title_id)
    values (p_user, 'title_beginning') on conflict do nothing;
  insert into public.reward_daily (user_id, day)
    values (p_user, public.reward_today()) on conflict do nothing;
end $$;

-- Unlock every title the stored stats already earn, plus the weekly
-- crown: last week's #1 keeps أسطورة الموسم forever.
create or replace function public.reward_unlock_titles(p_user uuid)
returns text[] language plpgsql security definer set search_path = public as $$
declare
  w public.reward_wallets%rowtype;
  v_comments integer;
  v_completed integer;
  v_new text[] := '{}';
  v_week_start date := date_trunc('week', public.reward_today())::date;
  v_crowned boolean;
begin
  perform public.reward_ensure(p_user);
  select * into w from public.reward_wallets where user_id = p_user;
  select (select count(*) from public.posts where user_id = p_user)
       + (select count(*) from public.replies where user_id = p_user)
       + (select count(*) from public.episode_comments where user_id = p_user)
    into v_comments;
  select greatest(w.stats_completed,
           (select count(*) from public.library_entries
             where user_id = p_user and status = 'completed'))
    into v_completed;

  with earned(title_id) as (
    select 'title_beginning'
    union all select 'title_first_complete' where v_completed >= 1
    union all select 'title_seven_days' where w.streak_days >= 7
    union all select 'title_hundred_episodes' where w.stats_episodes >= 100
    union all select 'title_five_hundred_chapters' where w.stats_chapters >= 500
    union all select 'title_ten_complete' where v_completed >= 10
    union all select 'title_community_voice' where v_comments >= 50
  ), ins as (
    insert into public.reward_titles (user_id, title_id)
    select p_user, title_id from earned
    on conflict do nothing returning title_id
  )
  select coalesce(array_agg(title_id), '{}') into v_new from ins;

  -- Previous completed week: was this user its top earner?
  select exists (
    select 1 from (
      select user_id, sum(amount) as pts from public.reward_ledger
      where amount > 0 and day >= v_week_start - 7 and day < v_week_start
      group by user_id order by pts desc, user_id limit 1
    ) top where top.user_id = p_user
  ) into v_crowned;
  if v_crowned then
    insert into public.reward_titles (user_id, title_id)
    values (p_user, 'title_season_legend') on conflict do nothing;
    if found then v_new := v_new || 'title_season_legend'; end if;
  end if;
  return v_new;
end $$;

create or replace function public.rewards_state()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  w public.reward_wallets%rowtype;
  d public.reward_daily%rowtype;
  e public.reward_equipped%rowtype;
  v_comments integer;
  v_completed integer;
  v_week_start date := date_trunc('week', public.reward_today())::date;
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  perform public.reward_ensure(v_user);
  perform public.reward_unlock_titles(v_user);
  select * into w from public.reward_wallets where user_id = v_user;
  select * into d from public.reward_daily
    where user_id = v_user and day = public.reward_today();
  select * into e from public.reward_equipped where user_id = v_user;
  select (select count(*) from public.posts where user_id = v_user)
       + (select count(*) from public.replies where user_id = v_user)
       + (select count(*) from public.episode_comments where user_id = v_user)
    into v_comments;
  select greatest(w.stats_completed,
           (select count(*) from public.library_entries
             where user_id = v_user and status = 'completed'))
    into v_completed;
  return jsonb_build_object(
    'balance', w.balance,
    'lifetime_points', w.lifetime_points,
    'streak_days', w.streak_days,
    'cap_used', coalesce(d.cap_used, 0),
    'quests', jsonb_build_object(
      'episode', coalesce(d.episode_done, false),
      'chapter', coalesce(d.chapter_done, false),
      'comment', coalesce(d.comment_done, false),
      'bonus', coalesce(d.quest_bonus_done, false)),
    'inventory', coalesce((select jsonb_agg(item_id)
      from public.reward_inventory where user_id = v_user), '[]'::jsonb),
    'equipped', jsonb_build_object(
      'frame', e.frame, 'name_color', e.name_color,
      'background', e.background, 'companion', e.companion,
      'mia_motion', e.mia_motion, 'title_id', e.title_id),
    'titles_unlocked', coalesce((select jsonb_agg(title_id)
      from public.reward_titles where user_id = v_user), '[]'::jsonb),
    'stats', jsonb_build_object(
      'episodes', w.stats_episodes, 'chapters', w.stats_chapters,
      'completed', v_completed, 'comments', v_comments,
      'streak', w.streak_days),
    'weekly_points', coalesce((select sum(amount) from public.reward_ledger
      where user_id = v_user and amount > 0 and day >= v_week_start), 0),
    'week_days_left', 7 - (public.reward_today() - v_week_start)
  );
end $$;

-- Earn. Kinds and amounts are the preview's; ref dedupes one unit
-- (media:episode, media:chapter, comment id, media id for complete).
create or replace function public.rewards_earn(p_kind text, p_ref text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_today date := public.reward_today();
  v_amount integer;
  v_cap_room integer;
  d public.reward_daily%rowtype;
  w public.reward_wallets%rowtype;
  v_bonus integer := 0;
  v_new_titles text[] := '{}';
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  if p_kind not in ('episode','chapter','comment','login','complete') then
    raise exception 'bad_kind';
  end if;
  perform public.reward_ensure(v_user);
  select * into w from public.reward_wallets where user_id = v_user for update;
  select * into d from public.reward_daily
    where user_id = v_user and day = v_today for update;

  v_amount := case p_kind
    when 'episode' then 10 when 'chapter' then 8
    when 'comment' then 5 when 'login' then 15
    when 'complete' then 50 end;

  if p_kind = 'login' then
    if d.login_done then
      return jsonb_build_object('earned', 0, 'balance', w.balance,
        'streak_days', w.streak_days, 'new_titles', '[]'::jsonb);
    end if;
    -- Streak with one freeze day per week.
    if w.last_active_day = v_today - 1 then
      w.streak_days := w.streak_days + 1;
    elsif w.last_active_day = v_today - 2
      and (w.freeze_week is null
           or w.freeze_week < date_trunc('week', v_today)::date) then
      w.streak_days := w.streak_days + 1;
      w.freeze_week := date_trunc('week', v_today)::date;
    elsif w.last_active_day is distinct from v_today then
      w.streak_days := 1;
    end if;
    update public.reward_wallets
      set streak_days = w.streak_days, last_active_day = v_today,
          freeze_week = w.freeze_week, updated_at = now()
      where user_id = v_user;
    update public.reward_daily set login_done = true
      where user_id = v_user and day = v_today;
    p_ref := v_today::text;
  end if;

  if p_kind in ('episode','chapter') then
    v_cap_room := 60 - d.cap_used;
    if v_cap_room <= 0 then
      return jsonb_build_object('earned', 0, 'capped', true,
        'balance', w.balance, 'new_titles', '[]'::jsonb);
    end if;
    v_amount := least(v_amount, v_cap_room);
  end if;

  insert into public.reward_ledger (user_id, kind, amount, ref, day)
  values (v_user, p_kind, v_amount, coalesce(p_ref, ''), v_today)
  on conflict (user_id, kind, ref) where ref <> '' do nothing;
  if not found then
    return jsonb_build_object('earned', 0, 'duplicate', true,
      'balance', w.balance, 'new_titles', '[]'::jsonb);
  end if;

  if p_kind in ('episode','chapter') then
    update public.reward_daily set cap_used = cap_used + v_amount
      where user_id = v_user and day = v_today;
  end if;
  update public.reward_daily set
    episode_done = episode_done or p_kind = 'episode',
    chapter_done = chapter_done or p_kind = 'chapter',
    comment_done = comment_done or p_kind = 'comment'
    where user_id = v_user and day = v_today
    returning * into d;

  if d.episode_done and d.chapter_done and d.comment_done
     and not d.quest_bonus_done then
    insert into public.reward_ledger (user_id, kind, amount, ref, day)
    values (v_user, 'quest_bonus', 20, v_today::text, v_today)
    on conflict (user_id, kind, ref) where ref <> '' do nothing;
    if found then
      v_bonus := 20;
      update public.reward_daily set quest_bonus_done = true
        where user_id = v_user and day = v_today;
    end if;
  end if;

  update public.reward_wallets
    set balance = balance + v_amount + v_bonus,
        lifetime_points = lifetime_points + v_amount + v_bonus,
        updated_at = now()
    where user_id = v_user returning balance into w.balance;

  v_new_titles := public.reward_unlock_titles(v_user);
  return jsonb_build_object(
    'earned', v_amount, 'quest_bonus', v_bonus, 'balance', w.balance,
    'streak_days', (select streak_days from public.reward_wallets
                     where user_id = v_user),
    'new_titles', to_jsonb(v_new_titles));
end $$;

create or replace function public.rewards_sync_stats(
  p_episodes integer, p_chapters integer, p_completed integer)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  perform public.reward_ensure(v_user);
  update public.reward_wallets set
    stats_episodes = greatest(stats_episodes, greatest(coalesce(p_episodes,0),0)),
    stats_chapters = greatest(stats_chapters, greatest(coalesce(p_chapters,0),0)),
    stats_completed = greatest(stats_completed, greatest(coalesce(p_completed,0),0)),
    updated_at = now()
    where user_id = v_user;
  return jsonb_build_object(
    'new_titles', to_jsonb(public.reward_unlock_titles(v_user)));
end $$;

create or replace function public.rewards_buy(p_item text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_price integer;
  v_category text;
  w public.reward_wallets%rowtype;
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  select price, category into v_price, v_category
    from public.reward_catalog() where item_id = p_item;
  if v_price is null then raise exception 'bad_item'; end if;
  perform public.reward_ensure(v_user);
  if exists (select 1 from public.reward_inventory
             where user_id = v_user and item_id = p_item) then
    return public.rewards_equip(p_item);
  end if;
  select * into w from public.reward_wallets where user_id = v_user for update;
  if w.balance < v_price then
    return jsonb_build_object('ok', false, 'missing', v_price - w.balance,
      'balance', w.balance);
  end if;
  insert into public.reward_ledger (user_id, kind, amount, ref, day)
  values (v_user, 'buy', -v_price, p_item, public.reward_today());
  insert into public.reward_inventory (user_id, item_id)
  values (v_user, p_item) on conflict do nothing;
  update public.reward_wallets set balance = balance - v_price,
    updated_at = now() where user_id = v_user returning balance into w.balance;
  perform public.rewards_equip(p_item);
  return jsonb_build_object('ok', true, 'balance', w.balance);
end $$;

create or replace function public.rewards_equip(p_item text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_category text;
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  select category into v_category
    from public.reward_catalog() where item_id = p_item;
  if v_category is null then raise exception 'bad_item'; end if;
  perform public.reward_ensure(v_user);
  if not exists (select 1 from public.reward_inventory
                 where user_id = v_user and item_id = p_item) then
    raise exception 'not_owned';
  end if;
  update public.reward_equipped set
    frame = case when v_category = 'frame' then p_item else frame end,
    name_color = case when v_category = 'name_color' then p_item else name_color end,
    background = case when v_category = 'background' then p_item else background end,
    companion = case when v_category = 'companion' then p_item else companion end,
    mia_motion = case when v_category = 'mia_motion' then p_item else mia_motion end
    where user_id = v_user;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.rewards_select_title(p_title text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  perform public.reward_ensure(v_user);
  perform public.reward_unlock_titles(v_user);
  if not exists (select 1 from public.reward_titles
                 where user_id = v_user and title_id = p_title) then
    raise exception 'title_locked';
  end if;
  update public.reward_equipped set title_id = p_title where user_id = v_user;
  return jsonb_build_object('ok', true);
end $$;

-- Public cosmetics for comment/post authors: equipped look + title only.
create or replace function public.rewards_cosmetics(p_user_ids uuid[])
returns jsonb language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', e.user_id, 'frame', e.frame, 'name_color', e.name_color,
    'background', e.background, 'companion', e.companion,
    'title_id', e.title_id)), '[]'::jsonb)
  from public.reward_equipped e
  where e.user_id = any (p_user_ids)
$$;

-- Leaderboard: weekly (resets Monday, Tripoli) or permanent.
-- Trend = rank movement vs the previous comparable window.
create or replace function public.rewards_leaderboard(p_board text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_week_start date := date_trunc('week', public.reward_today())::date;
  v_from date;
  v_prev_from date;
  v_prev_to date;
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  if p_board not in ('weekly','all') then raise exception 'bad_board'; end if;
  perform public.reward_ensure(v_user);
  if p_board = 'weekly' then
    v_from := v_week_start; v_prev_from := v_week_start - 7; v_prev_to := v_week_start;
  else
    v_from := date '2000-01-01';
    v_prev_from := date '2000-01-01';
    v_prev_to := public.reward_today() - 7;
  end if;
  return (
    with cur as (
      select user_id, sum(amount)::integer as points
      from public.reward_ledger
      where amount > 0 and day >= v_from
      group by user_id
    ), prev as (
      select user_id, sum(amount)::integer as points
      from public.reward_ledger
      where amount > 0 and day >= v_prev_from and day < v_prev_to
      group by user_id
    ), prev_ranked as (
      select user_id,
        rank() over (order by points desc, user_id) as rnk
      from prev
    ), ranked as (
      select c.user_id, c.points,
        rank() over (order by c.points desc, c.user_id) as rnk,
        (select rnk from prev_ranked p2 where p2.user_id = c.user_id)
          as prev_rnk
      from cur c
    ), mine as (
      select * from ranked where user_id = v_user
    ), above as (
      select r.points, coalesce(nullif(pr.display_name,''),'مستخدم Anivio') as name
      from ranked r left join public.profiles pr on pr.id = r.user_id
      where r.rnk = (select rnk - 1 from mine)
      order by r.points desc limit 1
    )
    select jsonb_build_object(
      'board', p_board,
      'week_days_left', 7 - (public.reward_today() - v_week_start),
      'rows', coalesce((
        select jsonb_agg(row order by (row->>'rank')::integer)
        from (
          select jsonb_build_object(
            'rank', r.rnk, 'user_id', r.user_id,
            'name', coalesce(nullif(pr.display_name,''),'مستخدم Anivio'),
            'avatar_url', pr.avatar_url,
            'points', r.points,
            'trend', case when r.prev_rnk is null then null
                          else (r.prev_rnk - r.rnk)::integer end,
            'is_me', r.user_id = v_user,
            'frame', e.frame, 'name_color', e.name_color,
            'title_id', e.title_id) as row
          from ranked r
          left join public.profiles pr on pr.id = r.user_id
          left join public.reward_equipped e on e.user_id = r.user_id
          where r.rnk <= 20
        ) s), '[]'::jsonb),
      'me', (select jsonb_build_object(
          'rank', rnk, 'points', points,
          'above_points', (select points from above),
          'above_name', (select name from above))
        from mine)
    )
  );
end $$;

revoke all on function public.reward_catalog(), public.reward_today(),
  public.reward_ensure(uuid), public.reward_unlock_titles(uuid)
  from public, anon, authenticated;
revoke all on function public.rewards_state(), public.rewards_earn(text,text),
  public.rewards_sync_stats(integer,integer,integer),
  public.rewards_buy(text), public.rewards_equip(text),
  public.rewards_select_title(text), public.rewards_cosmetics(uuid[]),
  public.rewards_leaderboard(text) from public, anon;
grant execute on function public.rewards_state(),
  public.rewards_earn(text,text),
  public.rewards_sync_stats(integer,integer,integer),
  public.rewards_buy(text), public.rewards_equip(text),
  public.rewards_select_title(text), public.rewards_cosmetics(uuid[]),
  public.rewards_leaderboard(text) to authenticated;
