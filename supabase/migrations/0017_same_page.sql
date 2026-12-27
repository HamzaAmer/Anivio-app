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
