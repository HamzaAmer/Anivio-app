-- Anivio 0017: «على نفس الصفحة» phase 1 core. FILE ONLY — do not apply
-- without Hamza's explicit order. Safe to re-run.
-- Numbered 0017 because 0016 (security length caps) was applied live
-- 2026-12-26 but is not on main yet; renumber if that changes.
--
-- Spoiler safety is server-side, never client-only:
--   * predictions: insert only while the episode/chapter is NOT completed
--     (public.progress position < number) and the poll is unlocked.
--   * moment reactions: read only through same_page_reactions_list();
--     a viewer who completed the unit sees all, a viewer inside it sees
--     only reactions at or before the position they claim (claiming more
--     only spoils yourself), a viewer before it sees none.
--   * council: read/write only after completion (progress >= number).
--   * poll aggregates: revealed only after completion or poll lock.
-- Direct table reads are denied except a user's own predictions; every
-- social read goes through the security-definer RPCs below, which also
-- hide blocked users (public.dm_blocked, from 0005).

-- ---------------------------------------------------------------- polls
create table if not exists public.same_page_polls (
  id uuid primary key default gen_random_uuid(),
  media_id integer not null,
  kind text not null check (kind in ('episode','chapter')),
  number text not null check (char_length(number) between 1 and 12),
  question text not null check (char_length(btrim(question)) between 1 and 280),
  options jsonb not null check (jsonb_typeof(options) = 'array'
    and jsonb_array_length(options) between 2 and 4),
  correct_option integer check (correct_option between 0 and 3),
  created_at timestamptz not null default now(),
  unique (media_id, kind, number)
);

create table if not exists public.same_page_predictions (
  poll_id uuid not null references public.same_page_polls (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  option_index integer not null check (option_index between 0 and 3),
  note text check (note is null or char_length(note) <= 280),
  created_at timestamptz not null default now(),
  primary key (poll_id, user_id)
);

-- ------------------------------------------------------- moment reactions
create table if not exists public.same_page_reactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  username text not null default '',
  media_id integer not null,
  kind text not null check (kind in ('episode','chapter')),
  number text not null check (char_length(number) between 1 and 12),
  at_seconds integer check (at_seconds between 0 and 86400),
  at_page integer check (at_page between 1 and 10000),
  body text not null check (char_length(btrim(body)) between 1 and 500),
  created_at timestamptz not null default now(),
  check ((kind = 'episode' and at_seconds is not null and at_page is null)
      or (kind = 'chapter' and at_page is not null and at_seconds is null))
);
create index if not exists same_page_reactions_idx
  on public.same_page_reactions (media_id, kind, number, at_seconds, at_page);

create table if not exists public.same_page_reaction_petals (
  reaction_id uuid not null references public.same_page_reactions (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  primary key (reaction_id, user_id)
);

-- ---------------------------------------------------------------- council
create table if not exists public.same_page_council (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  username text not null default '',
  media_id integer not null,
  kind text not null check (kind in ('episode','chapter')),
  number text not null check (char_length(number) between 1 and 12),
  parent_id uuid references public.same_page_council (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index if not exists same_page_council_idx
  on public.same_page_council (media_id, kind, number, created_at desc);

-- ------------------------------------------------------------- RLS: deny
alter table public.same_page_polls enable row level security;
alter table public.same_page_predictions enable row level security;
alter table public.same_page_reactions enable row level security;
alter table public.same_page_reaction_petals enable row level security;
alter table public.same_page_council enable row level security;

revoke all on public.same_page_polls from anon, authenticated;
revoke all on public.same_page_predictions from anon, authenticated;
revoke all on public.same_page_reactions from anon, authenticated;
revoke all on public.same_page_reaction_petals from anon, authenticated;
revoke all on public.same_page_council from anon, authenticated;

-- Own predictions are the only direct read (so the UI can show your pick
-- before completion without revealing anyone else's).
drop policy if exists spp_own_select on public.same_page_predictions;
create policy spp_own_select on public.same_page_predictions
  for select to authenticated using (user_id = auth.uid());
grant select on public.same_page_predictions to authenticated;

-- ------------------------------------------------------------ helpers
-- Completed position for a work, numeric; -1 when nothing recorded.
create or replace function public.same_page_progress(p_media integer, p_kind text)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((
    select case when position ~ '^[0-9]+(\.[0-9]+)?$'
                then position::numeric else -1 end
    from public.progress
    where user_id = auth.uid() and media_id = p_media and kind = p_kind
  ), -1)
$$;

create or replace function public.same_page_username()
returns text language sql stable security definer set search_path = public as $$
  select username from public.profiles where id = auth.uid()
$$;

-- ------------------------------------------------------------- poll RPCs
-- The poll for a unit plus the caller's own pick. Aggregates and the
-- correct option stay hidden until completion or lock.
create or replace function public.same_page_poll(
  p_media integer, p_kind text, p_number text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_poll public.same_page_polls;
  v_done boolean;
  v_mine integer;
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  select * into v_poll from public.same_page_polls
   where media_id = p_media and kind = p_kind and number = p_number;
  if not found then return null; end if;
  v_done := public.same_page_progress(p_media, p_kind) >= p_number::numeric
            or v_poll.correct_option is not null;
  select option_index into v_mine from public.same_page_predictions
   where poll_id = v_poll.id and user_id = auth.uid();
  return jsonb_build_object(
    'id', v_poll.id, 'question', v_poll.question, 'options', v_poll.options,
    'my_option', v_mine, 'revealed', v_done,
    'correct_option', case when v_done then v_poll.correct_option end,
    'counts', case when v_done then (
      select coalesce(jsonb_agg(c order by i), '[]'::jsonb) from (
        select i, count(pr.*) as c
        from generate_series(0, jsonb_array_length(v_poll.options) - 1) i
        left join public.same_page_predictions pr
          on pr.poll_id = v_poll.id and pr.option_index = i
        group by i) s) end);
end $$;

create or replace function public.same_page_predict(
  p_poll uuid, p_option integer, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_poll public.same_page_polls;
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  select * into v_poll from public.same_page_polls where id = p_poll;
  if not found then raise exception 'poll not found'; end if;
  if v_poll.correct_option is not null then raise exception 'poll locked'; end if;
  if p_option < 0 or p_option >= jsonb_array_length(v_poll.options) then
    raise exception 'bad option'; end if;
  if public.same_page_progress(v_poll.media_id, v_poll.kind)
       >= v_poll.number::numeric then
    raise exception 'already completed'; end if;
  insert into public.same_page_predictions (poll_id, user_id, option_index, note)
  values (p_poll, auth.uid(), p_option, nullif(btrim(coalesce(p_note, '')), ''))
  on conflict (poll_id, user_id)
  do update set option_index = excluded.option_index, note = excluded.note;
end $$;

-- --------------------------------------------------------- reaction RPCs
create or replace function public.same_page_reactions_list(
  p_media integer, p_kind text, p_number text,
  p_up_to_seconds integer default null, p_up_to_page integer default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_done boolean;
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  v_done := public.same_page_progress(p_media, p_kind) >= p_number::numeric;
  return coalesce((
    select jsonb_agg(row_to_json(r) order by r.at_seconds nulls last, r.at_page nulls last, r.created_at)
    from (
      select x.id, x.username, x.body, x.at_seconds, x.at_page, x.created_at,
             (select count(*) from public.same_page_reaction_petals pt
               where pt.reaction_id = x.id) as petals,
             exists (select 1 from public.same_page_reaction_petals pt
               where pt.reaction_id = x.id and pt.user_id = auth.uid()) as mine_petal
      from public.same_page_reactions x
      where x.media_id = p_media and x.kind = p_kind and x.number = p_number
        and not public.dm_blocked(auth.uid(), x.user_id)
        and (v_done
             or (p_kind = 'episode' and p_up_to_seconds is not null
                 and x.at_seconds <= p_up_to_seconds)
             or (p_kind = 'chapter' and p_up_to_page is not null
                 and x.at_page <= p_up_to_page))
      limit 200
    ) r), '[]'::jsonb);
end $$;

create or replace function public.same_page_react(
  p_media integer, p_kind text, p_number text, p_body text,
  p_at_seconds integer default null, p_at_page integer default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_name text;
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  v_name := public.same_page_username();
  if v_name is null then raise exception 'username required'; end if;
  if (select count(*) from public.same_page_reactions
       where user_id = auth.uid()
         and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'slow down'; end if;
  insert into public.same_page_reactions
    (user_id, username, media_id, kind, number, at_seconds, at_page, body)
  values (auth.uid(), v_name, p_media, p_kind, p_number,
          p_at_seconds, p_at_page, btrim(p_body))
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.same_page_petal(p_reaction uuid)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  if exists (select 1 from public.same_page_reaction_petals
              where reaction_id = p_reaction and user_id = auth.uid()) then
    delete from public.same_page_reaction_petals
     where reaction_id = p_reaction and user_id = auth.uid();
    return false;
  end if;
  insert into public.same_page_reaction_petals (reaction_id, user_id)
  values (p_reaction, auth.uid());
  return true;
end $$;

-- ---------------------------------------------------------- council RPCs
create or replace function public.same_page_council_list(
  p_media integer, p_kind text, p_number text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  if public.same_page_progress(p_media, p_kind) < p_number::numeric then
    raise exception 'council locked until completion'; end if;
  return coalesce((
    select jsonb_agg(row_to_json(r) order by r.created_at desc)
    from (
      select c.id, c.parent_id, c.username, c.body, c.created_at,
             c.user_id = auth.uid() as mine
      from public.same_page_council c
      where c.media_id = p_media and c.kind = p_kind and c.number = p_number
        and not public.dm_blocked(auth.uid(), c.user_id)
      limit 200
    ) r), '[]'::jsonb);
end $$;

create or replace function public.same_page_council_post(
  p_media integer, p_kind text, p_number text, p_body text,
  p_parent uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_name text;
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  if public.same_page_progress(p_media, p_kind) < p_number::numeric then
    raise exception 'council locked until completion'; end if;
  v_name := public.same_page_username();
  if v_name is null then raise exception 'username required'; end if;
  if (select count(*) from public.same_page_council
       where user_id = auth.uid()
         and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'slow down'; end if;
  insert into public.same_page_council
    (user_id, username, media_id, kind, number, parent_id, body)
  values (auth.uid(), v_name, p_media, p_kind, p_number, p_parent, btrim(p_body))
  returning id into v_id;
  return v_id;
end $$;

-- Presence: how many others completed this unit (aggregate only).
create or replace function public.same_page_presence(
  p_media integer, p_kind text, p_number text)
returns integer language sql stable security definer set search_path = public as $$
  select count(*)::integer from public.progress
   where media_id = p_media and kind = p_kind
     and position ~ '^[0-9]+(\.[0-9]+)?$'
     and position::numeric >= p_number::numeric
     and user_id <> auth.uid()
$$;

revoke all on function public.same_page_progress(integer, text) from anon, authenticated;
revoke all on function public.same_page_username() from anon, authenticated;
grant execute on function public.same_page_poll(integer, text, text) to authenticated;
grant execute on function public.same_page_predict(uuid, integer, text) to authenticated;
grant execute on function public.same_page_reactions_list(integer, text, text, integer, integer) to authenticated;
grant execute on function public.same_page_react(integer, text, text, text, integer, integer) to authenticated;
grant execute on function public.same_page_petal(uuid) to authenticated;
grant execute on function public.same_page_council_list(integer, text, text) to authenticated;
grant execute on function public.same_page_council_post(integer, text, text, text, uuid) to authenticated;
grant execute on function public.same_page_presence(integer, text, text) to authenticated;

-- ============================================================ phase 2
-- Companions, duel, streak, league, premiere, privacy, notifications,
-- Mia prediction engine. Same rule: FILE ONLY, server-side boundaries.
create table if not exists public.same_page_companions (
  user_id uuid not null references auth.users(id) on delete cascade,
  companion_id uuid not null references auth.users(id) on delete cascade,
  accepted boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (user_id, companion_id), check (user_id <> companion_id));
create table if not exists public.same_page_duels (
  id uuid primary key default gen_random_uuid(),
  challenger uuid not null references auth.users(id) on delete cascade,
  opponent uuid not null references auth.users(id) on delete cascade,
  media_id integer not null, kind text not null check (kind in ('episode','chapter')),
  number text not null, created_at timestamptz not null default now(),
  unique (challenger, opponent, media_id, kind, number));
create table if not exists public.same_page_activity (
  user_id uuid not null references auth.users(id) on delete cascade,
  day date not null default current_date, primary key (user_id, day));
create table if not exists public.same_page_premieres (
  id uuid primary key default gen_random_uuid(),
  media_id integer not null, kind text not null check (kind in ('episode','chapter')),
  number text not null, title text not null, premiere_at timestamptz not null,
  unique (media_id, kind, number));
create table if not exists public.same_page_privacy (
  user_id uuid primary key references auth.users(id) on delete cascade,
  share_progress boolean not null default false,
  accept_companions boolean not null default true,
  notify_replies boolean not null default true,
  notify_prediction boolean not null default true,
  notify_premiere boolean not null default true);
create table if not exists public.same_page_notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('reply','prediction','premiere','duel','companion')),
  body text not null check (char_length(body) between 1 and 280),
  read_at timestamptz, created_at timestamptz not null default now());
alter table public.same_page_companions enable row level security;
alter table public.same_page_duels enable row level security;
alter table public.same_page_activity enable row level security;
alter table public.same_page_premieres enable row level security;
alter table public.same_page_privacy enable row level security;
alter table public.same_page_notifications enable row level security;
revoke all on public.same_page_companions, public.same_page_duels,
  public.same_page_activity, public.same_page_premieres,
  public.same_page_privacy, public.same_page_notifications
  from anon, authenticated;

-- Mia prediction engine: spoiler-safe by construction. Questions use
-- ONLY the unit number and rotating generic templates — never plot,
-- synopsis, characters or any source data past the viewer's boundary.
-- Correct option is set later by service role only (no grant below).
create or replace function public.same_page_ensure_poll(
  p_media integer, p_kind text, p_number text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_i integer := (abs(hashtext(p_media::text||p_kind||p_number)) % 4);
  v_q text; v_o jsonb;
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  if public.same_page_progress(p_media,p_kind) >= p_number::numeric then
    return public.same_page_poll(p_media,p_kind,p_number); end if;
  v_q := (array[
    'توقّع ميا: كيف بتنتهي هذه الوحدة؟',
    'توقّع ميا: شن أكبر لحظة جاية؟',
    'توقّع ميا: من بيخطف المشهد؟',
    'توقّع ميا: النهاية بتخلّيك تكمّل طول؟'])[v_i+1];
  v_o := (array[
    '["نهاية هادية","مفاجأة كبيرة","تعليقة قوية"]'::jsonb,
    '["مواجهة","كشف سر","لحظة مؤثرة"]'::jsonb,
    '["البطل","شخصية جانبية","وجه جديد"]'::jsonb,
    '["أكيد","يمكن","نوقف شوية"]'::jsonb])[v_i+1];
  insert into public.same_page_polls (media_id,kind,number,question,options)
  values (p_media,p_kind,p_number,v_q,v_o)
  on conflict (media_id,kind,number) do nothing;
  return public.same_page_poll(p_media,p_kind,p_number);
end $$;

create or replace function public.same_page_companion_invite(p_username text)
returns void language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  select id into v_id from public.profiles where username = p_username;
  if v_id is null or v_id = auth.uid() then raise exception 'bad companion'; end if;
  if exists (select 1 from public.same_page_privacy
             where user_id=v_id and not accept_companions) then
    raise exception 'companions closed'; end if;
  if public.dm_blocked(auth.uid(), v_id) then raise exception 'blocked'; end if;
  insert into public.same_page_companions (user_id,companion_id)
  values (auth.uid(),v_id) on conflict do nothing;
  insert into public.same_page_notifications (user_id,kind,body)
  values (v_id,'companion','دعوة رفيق جديدة على نفس الصفحة');
end $$;

create or replace function public.same_page_companion_accept(p_username text)
returns void language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  select id into v_id from public.profiles where username = p_username;
  update public.same_page_companions set accepted=true
   where user_id=v_id and companion_id=auth.uid();
  insert into public.same_page_companions (user_id,companion_id,accepted)
  values (auth.uid(),v_id,true)
  on conflict (user_id,companion_id) do update set accepted=true;
end $$;

create or replace function public.same_page_companions()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'username',pr.username,'accepted',c.accepted)),'[]'::jsonb)
  from public.same_page_companions c
  join public.profiles pr on pr.id=c.companion_id
  where c.user_id=auth.uid() and not public.dm_blocked(auth.uid(),c.companion_id)
$$;

create or replace function public.same_page_duel_challenge(
  p_username text,p_media integer,p_kind text,p_number text)
returns void language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  select id into v_id from public.profiles where username=p_username;
  if v_id is null or v_id=auth.uid() then raise exception 'bad opponent'; end if;
  if public.same_page_progress(p_media,p_kind) >= p_number::numeric then
    raise exception 'already completed'; end if;
  insert into public.same_page_duels (challenger,opponent,media_id,kind,number)
  values (auth.uid(),v_id,p_media,p_kind,p_number) on conflict do nothing;
  insert into public.same_page_notifications (user_id,kind,body)
  values (v_id,'duel','تحدّي مبارزة توقّع جديد');
end $$;

-- League: points from correct predictions + petals received, this week.
create or replace function public.same_page_league()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(row_to_json(r) order by r.points desc),'[]'::jsonb)
  from (select pr.username,
    (select count(*)*10 from public.same_page_predictions p
       join public.same_page_polls po on po.id=p.poll_id
      where p.user_id=pr.id and po.correct_option=p.option_index
        and p.created_at > now()-interval '7 days')
    + (select count(*) from public.same_page_reaction_petals pt
       join public.same_page_reactions x on x.id=pt.reaction_id
      where x.user_id=pr.id and x.created_at > now()-interval '7 days')
    as points
    from public.profiles pr
    where not public.dm_blocked(auth.uid(),pr.id)
    order by points desc limit 20) r where r.points > 0
$$;

create or replace function public.same_page_premieres()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(row_to_json(r) order by r.premiere_at),'[]'::jsonb)
  from (select title,premiere_at,media_id,kind,number
        from public.same_page_premieres
        where premiere_at > now()-interval '1 day'
        order by premiere_at limit 10) r
$$;

create or replace function public.same_page_touch_activity()
returns void language sql security definer set search_path = public as $$
  insert into public.same_page_activity (user_id) values (auth.uid())
  on conflict do nothing
$$;

create or replace function public.same_page_my_standing()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_streak integer := 0; v_day date := current_date;
begin
  if not exists (select 1 from public.same_page_activity
                 where user_id=auth.uid() and day=v_day) then
    v_day := v_day - 1; end if;
  while exists (select 1 from public.same_page_activity
                where user_id=auth.uid() and day=v_day) loop
    v_streak := v_streak+1; v_day := v_day-1;
  end loop;
  return jsonb_build_object('streak',v_streak,
    'points',(select count(*)*10 from public.same_page_predictions p
       join public.same_page_polls po on po.id=p.poll_id
      where p.user_id=auth.uid() and po.correct_option=p.option_index),
    'companions',(select count(*) from public.same_page_companions
      where user_id=auth.uid() and accepted));
end $$;

create or replace function public.same_page_privacy_get()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce((select row_to_json(p)::jsonb from public.same_page_privacy p
                   where user_id=auth.uid()),
    '{"share_progress":false,"accept_companions":true,"notify_replies":true,
      "notify_prediction":true,"notify_premiere":true}'::jsonb)
$$;

create or replace function public.same_page_privacy_set(
  p_share boolean,p_accept boolean,p_replies boolean,
  p_prediction boolean,p_premiere boolean)
returns void language sql security definer set search_path = public as $$
  insert into public.same_page_privacy values
    (auth.uid(),p_share,p_accept,p_replies,p_prediction,p_premiere)
  on conflict (user_id) do update set share_progress=excluded.share_progress,
    accept_companions=excluded.accept_companions,
    notify_replies=excluded.notify_replies,
    notify_prediction=excluded.notify_prediction,
    notify_premiere=excluded.notify_premiere
$$;

grant execute on function public.same_page_ensure_poll(integer,text,text),
  public.same_page_companion_invite(text),
  public.same_page_companion_accept(text), public.same_page_companions(),
  public.same_page_duel_challenge(text,integer,text,text),
  public.same_page_league(), public.same_page_premieres(),
  public.same_page_touch_activity(), public.same_page_my_standing(),
  public.same_page_privacy_get(),
  public.same_page_privacy_set(boolean,boolean,boolean,boolean,boolean)
  to authenticated;
