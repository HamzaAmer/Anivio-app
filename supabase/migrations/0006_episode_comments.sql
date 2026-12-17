-- Anivio 0006: episode and chapter comments. File only, run it yourself. Safe to re-run.
-- Requires 0005 (uses the blocks table and reports).

create table if not exists public.episode_comments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  username text not null default '',
  media_id integer not null,
  kind text not null check (kind in ('episode','chapter')),
  number text not null check (char_length(number) between 1 and 12),
  parent_id uuid references public.episode_comments (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index if not exists episode_comments_thread_idx
  on public.episode_comments (media_id, kind, number, created_at desc);

alter table public.episode_comments enable row level security;
drop policy if exists ec_select on public.episode_comments;
create policy ec_select on public.episode_comments for select to authenticated
  using (not public.dm_blocked(auth.uid(), user_id));
drop policy if exists ec_insert on public.episode_comments;
create policy ec_insert on public.episode_comments for insert to authenticated
  with check (user_id = auth.uid());
drop policy if exists ec_delete on public.episode_comments;
create policy ec_delete on public.episode_comments for delete to authenticated
  using (user_id = auth.uid());

revoke all on public.episode_comments from anon;
revoke all on public.episode_comments from authenticated;
grant select, insert, delete on public.episode_comments to authenticated;

-- Server stamps the username and limits to 10 comments a minute.
create or replace function public.stamp_comment() returns trigger
language plpgsql security definer set search_path = public as $$
declare n text;
begin
  select username into n from public.profiles where id = new.user_id;
  if n is null then raise exception 'username required'; end if;
  new.username := n;
  if (select count(*) from public.episode_comments
      where user_id = new.user_id and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'slow down';
  end if;
  return new;
end $$;
drop trigger if exists episode_comments_stamp on public.episode_comments;
create trigger episode_comments_stamp before insert on public.episode_comments
  for each row execute function public.stamp_comment();
