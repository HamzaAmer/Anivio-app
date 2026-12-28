-- Titles/companions count ONLY watching/reading inside Anivio.
-- Imported history must not unlock. PREPARED LOCALLY — after 0024.
-- Recompute stats from the deduped in-app earn ledger, revoke
-- titles/companions the in-app stats do not earn, make
-- rewards_sync_stats a no-op, and increment stats in rewards_earn.
update public.reward_wallets w set
  stats_episodes = (select count(*) from public.reward_ledger l where l.user_id=w.user_id and l.kind='episode'),
  stats_chapters = (select count(*) from public.reward_ledger l where l.user_id=w.user_id and l.kind='chapter'),
  stats_completed = (select count(*) from public.reward_ledger l where l.user_id=w.user_id and l.kind='complete');
delete from public.reward_titles t using public.reward_wallets w
where t.user_id=w.user_id and (
  (t.title_id='title_first_complete' and w.stats_completed < 1) or
  (t.title_id='title_seven_days' and w.streak_days < 7) or
  (t.title_id='title_hundred_episodes' and w.stats_episodes < 100) or
  (t.title_id='title_five_hundred_chapters' and w.stats_chapters < 500) or
  (t.title_id='title_ten_complete' and w.stats_completed < 10));
delete from public.reward_inventory i using public.reward_wallets w
where i.user_id=w.user_id and (
  (i.item_id='companion_kai' and w.stats_episodes < 100) or
  (i.item_id='companion_mika' and w.stats_episodes < 25) or
  (i.item_id='companion_jin' and w.stats_episodes < 500) or
  (i.item_id='companion_haru' and w.stats_chapters < 100) or
  (i.item_id='companion_ren' and w.stats_chapters < 500) or
  (i.item_id='companion_aya' and w.stats_chapters < 1000) or
  (i.item_id='companion_taro' and w.stats_completed < 1) or
  (i.item_id='companion_noa' and w.stats_completed < 10) or
  (i.item_id='companion_kuro' and w.stats_completed < 25) or
  (i.item_id='companion_yuna' and w.streak_days < 7) or
  (i.item_id='companion_layla' and w.streak_days < 30));
create or replace function public.rewards_sync_stats(p_episodes integer, p_chapters integer, p_completed integer)
returns jsonb language sql security definer set search_path = public as $$
  select jsonb_build_object('new_titles','[]'::jsonb)
$$;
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
      -- Still watched/read in-app: count the achievement stat
      -- (deduped, 0 petals) even though the daily cap is full.
      insert into public.reward_ledger (user_id, kind, amount, ref, day)
      values (v_user, p_kind, 0, coalesce(p_ref,''), v_today)
      on conflict (user_id, kind, ref) where ref <> '' do nothing;
      if found then
        update public.reward_wallets set
          stats_episodes = stats_episodes + case when p_kind='episode' then 1 else 0 end,
          stats_chapters = stats_chapters + case when p_kind='chapter' then 1 else 0 end
        where user_id = v_user;
      end if;
      return jsonb_build_object('earned', 0, 'capped', true,
        'balance', w.balance,
        'new_titles', to_jsonb(public.reward_unlock_titles(v_user)));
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
    set stats_episodes = stats_episodes + case when p_kind='episode' then 1 else 0 end,
        stats_chapters = stats_chapters + case when p_kind='chapter' then 1 else 0 end,
        stats_completed = stats_completed + case when p_kind='complete' then 1 else 0 end,
        balance = balance + v_amount + v_bonus,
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
revoke all on function public.rewards_earn(text,text), public.rewards_sync_stats(integer,integer,integer) from public, anon;
grant execute on function public.rewards_earn(text,text), public.rewards_sync_stats(integer,integer,integer) to authenticated;

-- Completed count = in-app ledger only; imported library
-- 'completed' rows must never feed titles/companions/state.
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
  v_completed := w.stats_completed;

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


-- rewards_state: 0023 version (mia_outfit) with in-app completed.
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
  v_completed := w.stats_completed;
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
