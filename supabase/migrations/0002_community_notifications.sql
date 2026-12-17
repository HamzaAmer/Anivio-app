-- Anivio: community posts, replies, likes, notifications. Written as a file, not run.
-- Safe to re-run. Requires 0001_init.sql.

create table if not exists public.posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  author_name text not null default '',
  body text not null check (char_length(body) between 1 and 1000),
  media_id integer,
  created_at timestamptz not null default now()
);
create index if not exists posts_created_idx on public.posts (created_at desc);

create table if not exists public.replies (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  author_name text not null default '',
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index if not exists replies_post_idx on public.replies (post_id, created_at);

create table if not exists public.post_likes (
  post_id uuid not null references public.posts (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('reply', 'like', 'system')),
  title text not null,
  post_id uuid references public.posts (id) on delete cascade,
  read boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists notifications_user_idx on public.notifications (user_id, created_at desc);

-- Notify the post author when someone replies or likes (not for their own actions).
create or replace function public.notify_on_reply() returns trigger
language plpgsql security definer set search_path = public as $$
declare owner uuid;
begin
  select user_id into owner from public.posts where id = new.post_id;
  if owner is not null and owner <> new.user_id then
    insert into public.notifications (user_id, kind, title, post_id)
    values (owner, 'reply', coalesce(nullif(new.author_name, ''), 'Someone'), new.post_id);
  end if;
  return new;
end $$;

create or replace function public.notify_on_like() returns trigger
language plpgsql security definer set search_path = public as $$
declare owner uuid; who text;
begin
  select user_id into owner from public.posts where id = new.post_id;
  if owner is not null and owner <> new.user_id then
    select display_name into who from public.profiles where id = new.user_id;
    insert into public.notifications (user_id, kind, title, post_id)
    values (owner, 'like', coalesce(nullif(who, ''), 'Someone'), new.post_id);
  end if;
  return new;
end $$;

drop trigger if exists replies_notify on public.replies;
create trigger replies_notify after insert on public.replies
  for each row execute function public.notify_on_reply();
drop trigger if exists likes_notify on public.post_likes;
create trigger likes_notify after insert on public.post_likes
  for each row execute function public.notify_on_like();

alter table public.posts enable row level security;
alter table public.replies enable row level security;
alter table public.post_likes enable row level security;
alter table public.notifications enable row level security;

-- Signed-in users read everything public; write and delete only their own rows.
drop policy if exists posts_read on public.posts;
create policy posts_read on public.posts for select to authenticated using (true);
drop policy if exists posts_insert on public.posts;
create policy posts_insert on public.posts for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists posts_delete on public.posts;
create policy posts_delete on public.posts for delete to authenticated using (auth.uid() = user_id);

drop policy if exists replies_read on public.replies;
create policy replies_read on public.replies for select to authenticated using (true);
drop policy if exists replies_insert on public.replies;
create policy replies_insert on public.replies for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists replies_delete on public.replies;
create policy replies_delete on public.replies for delete to authenticated using (auth.uid() = user_id);

drop policy if exists likes_read on public.post_likes;
create policy likes_read on public.post_likes for select to authenticated using (true);
drop policy if exists likes_insert on public.post_likes;
create policy likes_insert on public.post_likes for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists likes_delete on public.post_likes;
create policy likes_delete on public.post_likes for delete to authenticated using (auth.uid() = user_id);

drop policy if exists notifications_own_read on public.notifications;
create policy notifications_own_read on public.notifications for select to authenticated using (auth.uid() = user_id);
drop policy if exists notifications_own_update on public.notifications;
create policy notifications_own_update on public.notifications for update to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists notifications_own_delete on public.notifications;
create policy notifications_own_delete on public.notifications for delete to authenticated using (auth.uid() = user_id);
-- No insert policy on notifications: only the security-definer triggers above create rows.

revoke all on public.posts, public.replies, public.post_likes, public.notifications from anon;
grant select, insert, delete on public.posts, public.replies, public.post_likes to authenticated;
grant select, update, delete on public.notifications to authenticated;
