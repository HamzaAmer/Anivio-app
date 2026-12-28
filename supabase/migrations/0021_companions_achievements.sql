-- Anivio: companions are earned by achievements, never sold.
-- PREPARED LOCALLY ONLY — not applied. Safe to re-run.
-- Requires 0019 (rewards) and 0001/0004 (profiles + column grants).
--
-- Owner decision: companions leave the store entirely and unlock
-- from real achievements, exactly like titles, hidden until earned.
-- Titles stay earned as before. This migration:
--   * reward_catalog() drops the twelve companions, so rewards_buy
--     (unchanged) rejects them server-side too. Anyone who already
--     bought one keeps it in inventory — nothing is taken away.
--   * reward_unlock_companions(p_user) grants every companion whose
--     threshold the stored stats already meet (same stats sources
--     as reward_unlock_titles: reward_wallets + comments count +
--     completed count + streak).
--   * rewards_equip() redefined: a companion unlocks first, then
--     equips; still missing -> raise 'not_earned'. Other categories
--     behave exactly as in 0019.
--   * rewards_state() redefined = 0019 version + unlock companions
--     before reading inventory, so state always carries every
--     earned companion.
--   * profiles.assistant_name: the user's own name for the
--     assistant, 1..24 chars when set (null = default «ميا»).
--   * Real display names everywhere (end of file): leaderboard and
--     comments show the user's real display name, never a fallback
--     while one exists in auth metadata.

-- Catalog without companions: purchasable looks only.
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
    ('mia_calm','mia_motion',0),
    ('mia_jump','mia_motion',300),
    ('mia_spin','mia_motion',450),
    ('mia_sleepy','mia_motion',300)
  ) as t(item_id, category, price)
$$;

-- Grant every companion the stored stats already earn. Thresholds
-- mirror companionAchievement() in app/lib/data/rewards.dart.
-- Returns the newly granted item ids.
create or replace function public.reward_unlock_companions(p_user uuid)
returns text[] language plpgsql security definer set search_path = public as $$
declare
  w public.reward_wallets%rowtype;
  v_comments integer;
  v_completed integer;
  v_new text[] := '{}';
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

  with earned(item_id) as (
    select 'companion_kai' where w.stats_episodes >= 100
    union all select 'companion_yuna' where w.streak_days >= 7
    union all select 'companion_ren' where w.stats_chapters >= 500
    union all select 'companion_saki' where v_comments >= 50
    union all select 'companion_taro' where v_completed >= 1
    union all select 'companion_mika' where w.stats_episodes >= 25
    union all select 'companion_haru' where w.stats_chapters >= 100
    union all select 'companion_noa' where v_completed >= 10
    union all select 'companion_layla' where w.streak_days >= 30
    union all select 'companion_jin' where w.stats_episodes >= 500
    union all select 'companion_aya' where w.stats_chapters >= 1000
    union all select 'companion_kuro' where v_completed >= 25
  ), ins as (
    insert into public.reward_inventory (user_id, item_id)
    select p_user, item_id from earned
    on conflict do nothing returning item_id
  )
  select coalesce(array_agg(item_id), '{}') into v_new from ins;
  return v_new;
end $$;

-- 0019 rewards_state, verbatim, plus unlock companions.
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
  perform public.reward_unlock_companions(v_user);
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
    'last_active_day', w.last_active_day,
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

-- 0019 rewards_equip, plus: companions are not in the catalog any
-- more, so recognise them explicitly, unlock first, and raise
-- 'not_earned' when the achievement is still missing. (No unequip
-- exists; «back to Mia» is a local app selection.)
create or replace function public.rewards_equip(p_item text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_category text;
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  if p_item in ('companion_kai','companion_yuna','companion_ren',
                'companion_saki','companion_taro','companion_mika',
                'companion_haru','companion_noa','companion_layla',
                'companion_jin','companion_aya','companion_kuro') then
    v_category := 'companion';
  else
    select category into v_category
      from public.reward_catalog() where item_id = p_item;
  end if;
  if v_category is null then raise exception 'bad_item'; end if;
  perform public.reward_ensure(v_user);
  if v_category = 'companion' then
    perform public.reward_unlock_companions(v_user);
    if not exists (select 1 from public.reward_inventory
                   where user_id = v_user and item_id = p_item) then
      raise exception 'not_earned';
    end if;
  elsif not exists (select 1 from public.reward_inventory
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

-- The user's own name for the assistant (null = default «ميا»).
alter table public.profiles add column if not exists assistant_name text;
alter table public.profiles drop constraint if exists profiles_assistant_name_len;
alter table public.profiles add constraint profiles_assistant_name_len
  check (assistant_name is null
         or char_length(assistant_name) between 1 and 24);
-- 0004 narrowed profile updates to named columns; add this one.
-- (Select is already table-level from 0001, own-row RLS applies.)
grant update (assistant_name) on public.profiles to authenticated;

-- Internal helpers stay internal; the two redefined RPCs keep the
-- exact 0019 grant shape.
revoke all on function public.reward_catalog(),
  public.reward_unlock_companions(uuid)
  from public, anon, authenticated;
revoke all on function public.rewards_state(), public.rewards_equip(text)
  from public, anon;
grant execute on function public.rewards_state(),
  public.rewards_equip(text) to authenticated;

-- ------------------------------------------------ real display names
-- The display name lives in auth user_metadata.display_name;
-- profiles.display_name was only written by the signup trigger, so
-- anyone who renamed themselves (or signed up before the trigger
-- carried the name) showed the leaderboard fallback «مستخدم Anivio»
-- and their username on comments instead of their real name.
-- Fix, in order: backfill profiles from auth metadata, make the
-- one public-name helper read metadata too, stamp posts / replies /
-- episode comments with that name, rewrite history to it, and
-- redefine the leaderboard to resolve the same chain. The client
-- now also mirrors renames into profiles.display_name; the column
-- grant for that already exists (0004) under the own-row update
-- policy (0001) — re-asserted here so this file stands alone.

grant update (display_name) on public.profiles to authenticated;

update public.profiles p
set display_name = btrim(u.raw_user_meta_data ->> 'display_name')
from auth.users u
where u.id = p.id
  and nullif(btrim(p.display_name), '') is null
  and nullif(btrim(u.raw_user_meta_data ->> 'display_name'), '') is not null;

-- The one public name for an author: profile display name, else
-- auth metadata display name, else username. Null when the user
-- has no name at all, so stamps can refuse and backfills can skip;
-- display callers coalesce to «مستخدم». (0015's version lacked the
-- metadata step and always fell back to «مستخدم».)
create or replace function public.public_author_name(uid uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    nullif(btrim(p.display_name), ''),
    nullif(btrim(u.raw_user_meta_data ->> 'display_name'), ''),
    nullif(btrim(p.username), '')
  )
  from auth.users u
  left join public.profiles p on p.id = u.id
  where u.id = uid;
$$;
revoke all on function public.public_author_name(uuid)
  from public, anon, authenticated;

-- Posts/replies stamped with the real display name. A display name
-- alone is enough to post; the old 0004 username requirement only
-- fires when there is no name at all. (Room messages, when the
-- 0015 trigger exists, pick this definition up automatically.)
create or replace function public.stamp_author_name() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare n text;
begin
  n := public.public_author_name(new.user_id);
  if n is null then raise exception 'username required'; end if;
  new.author_name := n;
  return new;
end $$;
drop trigger if exists posts_stamp_author on public.posts;
create trigger posts_stamp_author before insert on public.posts
  for each row execute function public.stamp_author_name();
drop trigger if exists replies_stamp_author on public.replies;
create trigger replies_stamp_author before insert on public.replies
  for each row execute function public.stamp_author_name();

-- Episode/chapter comments: the display column is named username
-- (0006) but now carries the real display name, same chain, same
-- 10-a-minute limit as before.
create or replace function public.stamp_comment() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare n text;
begin
  n := public.public_author_name(new.user_id);
  if n is null then raise exception 'username required'; end if;
  new.username := n;
  if (select count(*) from public.episode_comments
      where user_id = new.user_id
        and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'slow down';
  end if;
  return new;
end $$;
drop trigger if exists episode_comments_stamp on public.episode_comments;
create trigger episode_comments_stamp before insert
  on public.episode_comments
  for each row execute function public.stamp_comment();

-- History: existing rows get the real display name wherever one
-- resolves; rows whose author has no name at all keep what they
-- have. Re-running is a no-op once names match.
update public.posts t
set author_name = public.public_author_name(t.user_id)
where public.public_author_name(t.user_id) is not null
  and t.author_name is distinct from public.public_author_name(t.user_id);

update public.replies t
set author_name = public.public_author_name(t.user_id)
where public.public_author_name(t.user_id) is not null
  and t.author_name is distinct from public.public_author_name(t.user_id);

update public.episode_comments t
set username = public.public_author_name(t.user_id)
where public.public_author_name(t.user_id) is not null
  and t.username is distinct from public.public_author_name(t.user_id);

-- 0019 rewards_leaderboard, verbatim, except the name expression:
-- profile display name, else auth metadata display name, else
-- username, else «مستخدم» (was: display name else «مستخدم Anivio»).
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
      select r.points,
        coalesce(nullif(trim(pr.display_name), ''),
                 nullif(trim(au.raw_user_meta_data ->> 'display_name'), ''),
                 pr.username, 'مستخدم') as name
      from ranked r
      left join public.profiles pr on pr.id = r.user_id
      left join auth.users au on au.id = r.user_id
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
            'name', coalesce(nullif(trim(pr.display_name), ''),
                             nullif(trim(au.raw_user_meta_data ->> 'display_name'), ''),
                             pr.username, 'مستخدم'),
            'avatar_url', pr.avatar_url,
            'points', r.points,
            'trend', case when r.prev_rnk is null then null
                          else (r.prev_rnk - r.rnk)::integer end,
            'is_me', r.user_id = v_user,
            'frame', e.frame, 'name_color', e.name_color,
            'title_id', e.title_id) as row
          from ranked r
          left join public.profiles pr on pr.id = r.user_id
          left join auth.users au on au.id = r.user_id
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

revoke all on function public.rewards_leaderboard(text)
  from public, anon;
grant execute on function public.rewards_leaderboard(text)
  to authenticated;

notify pgrst, 'reload schema';
