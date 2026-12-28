-- Generated store items (16 frames, 16 backgrounds, 24 assistant outfits).
-- PREPARED LOCALLY ONLY — apply after 0022. Safe to re-run.
alter table public.reward_equipped add column if not exists mia_outfit text;
create or replace function public.reward_catalog()
returns table (item_id text, category text, price integer)
language sql immutable as $$
  select * from (values
    ('frame_sakura','frame',200),('frame_gold','frame',450),('frame_ice','frame',300),('frame_winter','frame',1000),
    ('name_crimson','name_color',150),('name_gold','name_color',300),('name_sky','name_color',150),('name_violet','name_color',200),
    ('bg_sakura_night','background',250),('bg_ocean','background',250),('bg_pink_dawn','background',400),
    ('mia_calm','mia_motion',0),('mia_jump','mia_motion',300),('mia_spin','mia_motion',450),('mia_sleepy','mia_motion',300),
    ('frame_gen_01','frame',200),
    ('frame_gen_02','frame',300),
    ('frame_gen_03','frame',450),
    ('frame_gen_04','frame',600),
    ('frame_gen_05','frame',200),
    ('frame_gen_06','frame',300),
    ('frame_gen_07','frame',450),
    ('frame_gen_08','frame',600),
    ('frame_gen_09','frame',200),
    ('frame_gen_10','frame',300),
    ('frame_gen_11','frame',450),
    ('frame_gen_12','frame',600),
    ('frame_gen_13','frame',200),
    ('frame_gen_14','frame',300),
    ('frame_gen_15','frame',450),
    ('frame_gen_16','frame',600),
    ('bg_gen_01','background',250),
    ('bg_gen_02','background',350),
    ('bg_gen_03','background',500),
    ('bg_gen_04','background',750),
    ('bg_gen_05','background',250),
    ('bg_gen_06','background',350),
    ('bg_gen_07','background',500),
    ('bg_gen_08','background',750),
    ('bg_gen_09','background',250),
    ('bg_gen_10','background',350),
    ('bg_gen_11','background',500),
    ('bg_gen_12','background',750),
    ('bg_gen_13','background',250),
    ('bg_gen_14','background',350),
    ('bg_gen_15','background',500),
    ('bg_gen_16','background',750),
    ('outfit_01','mia_outfit',300),
    ('outfit_02','mia_outfit',450),
    ('outfit_03','mia_outfit',650),
    ('outfit_04','mia_outfit',900),
    ('outfit_05','mia_outfit',300),
    ('outfit_06','mia_outfit',450),
    ('outfit_07','mia_outfit',650),
    ('outfit_08','mia_outfit',900),
    ('outfit_09','mia_outfit',300),
    ('outfit_10','mia_outfit',450),
    ('outfit_11','mia_outfit',650),
    ('outfit_12','mia_outfit',900),
    ('outfit_13','mia_outfit',300),
    ('outfit_14','mia_outfit',450),
    ('outfit_15','mia_outfit',650),
    ('outfit_16','mia_outfit',900),
    ('outfit_17','mia_outfit',300),
    ('outfit_18','mia_outfit',450),
    ('outfit_19','mia_outfit',650),
    ('outfit_20','mia_outfit',900),
    ('outfit_21','mia_outfit',300),
    ('outfit_22','mia_outfit',450),
    ('outfit_23','mia_outfit',650),
    ('outfit_24','mia_outfit',900)
  ) as t(item_id, category, price)
$$;
-- rewards_equip / rewards_state: 0021 versions + mia_outfit.
create or replace function public.rewards_equip(p_item text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_user uuid := auth.uid(); v_category text;
begin
  if v_user is null then raise exception 'not_signed_in'; end if;
  if p_item in ('companion_kai','companion_yuna','companion_ren','companion_saki','companion_taro','companion_mika','companion_haru','companion_noa','companion_layla','companion_jin','companion_aya','companion_kuro') then v_category := 'companion';
  else select category into v_category from public.reward_catalog() where item_id = p_item; end if;
  if v_category is null then raise exception 'bad_item'; end if;
  perform public.reward_ensure(v_user);
  if v_category = 'companion' then
    perform public.reward_unlock_companions(v_user);
    if not exists (select 1 from public.reward_inventory where user_id = v_user and item_id = p_item) then raise exception 'not_earned'; end if;
  elsif not exists (select 1 from public.reward_inventory where user_id = v_user and item_id = p_item) then raise exception 'not_owned'; end if;
  update public.reward_equipped set
    frame = case when v_category='frame' then p_item else frame end,
    name_color = case when v_category='name_color' then p_item else name_color end,
    background = case when v_category='background' then p_item else background end,
    companion = case when v_category='companion' then p_item else companion end,
    mia_motion = case when v_category='mia_motion' then p_item else mia_motion end,
    mia_outfit = case when v_category='mia_outfit' then p_item else mia_outfit end
  where user_id = v_user;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.reward_catalog() from public, anon, authenticated;
revoke all on function public.rewards_equip(text) from public, anon;
grant execute on function public.rewards_equip(text) to authenticated;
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
      'mia_motion', e.mia_motion, 'mia_outfit', e.mia_outfit, 'title_id', e.title_id),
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
revoke all on function public.rewards_state() from public, anon;
grant execute on function public.rewards_state() to authenticated;
