-- Anivio 0005: direct messages, blocks and reports. File only, run it yourself. Safe to re-run.
-- Requires 0004. End-to-end encrypted: the app encrypts on the phone, the server only
-- stores ciphertext, public keys and a passphrase-encrypted key backup (it cannot read messages).

alter table public.profiles add column if not exists dm_public_key text check (char_length(dm_public_key) <= 200);
alter table public.profiles add column if not exists dm_key_backup text check (char_length(dm_key_backup) <= 4000);

create table if not exists public.dm_conversations (
  id uuid primary key default gen_random_uuid(),
  user_a uuid not null references auth.users (id) on delete cascade,
  user_b uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  last_message_at timestamptz not null default now(),
  check (user_a < user_b),
  unique (user_a, user_b)
);

create table if not exists public.dm_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.dm_conversations (id) on delete cascade,
  sender_id uuid not null references auth.users (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 4000),  -- ciphertext (base64)
  nonce text not null check (char_length(nonce) <= 100),
  sender_pk text not null check (char_length(sender_pk) <= 200),
  recipient_pk text not null check (char_length(recipient_pk) <= 200),
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists dm_messages_conv_idx on public.dm_messages (conversation_id, created_at desc);

create table if not exists public.user_blocks (
  blocker_id uuid not null references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);

create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references auth.users (id) on delete cascade,
  target_type text not null check (target_type in ('post','reply','dm_message','episode_comment','user')),
  target_id text not null,
  reason text not null default '' check (char_length(reason) <= 500),
  -- for dm_message reports the reporter's phone attaches the decrypted text; the server cannot verify it
  evidence text not null default '' check (char_length(evidence) <= 2000),
  created_at timestamptz not null default now()
);

-- True if either user blocked the other.
create or replace function public.dm_blocked(a uuid, b uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from public.user_blocks
    where (blocker_id = a and blocked_id = b) or (blocker_id = b and blocked_id = a));
$$;

create or replace function public.dm_is_participant(conv uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from public.dm_conversations c
                 where c.id = conv and auth.uid() in (c.user_a, c.user_b));
$$;

alter table public.dm_conversations enable row level security;
alter table public.dm_messages enable row level security;
alter table public.user_blocks enable row level security;
alter table public.reports enable row level security;

drop policy if exists dm_conv_select on public.dm_conversations;
create policy dm_conv_select on public.dm_conversations for select to authenticated
  using (auth.uid() in (user_a, user_b));

drop policy if exists dm_msg_select on public.dm_messages;
create policy dm_msg_select on public.dm_messages for select to authenticated
  using (public.dm_is_participant(conversation_id));

drop policy if exists dm_msg_insert on public.dm_messages;
create policy dm_msg_insert on public.dm_messages for insert to authenticated
  with check (
    sender_id = auth.uid()
    and public.dm_is_participant(conversation_id)
    and not exists (
      select 1 from public.dm_conversations c
      where c.id = conversation_id
        and public.dm_blocked(c.user_a, c.user_b))
  );

drop policy if exists blocks_own_select on public.user_blocks;
create policy blocks_own_select on public.user_blocks for select to authenticated
  using (blocker_id = auth.uid());
drop policy if exists blocks_own_insert on public.user_blocks;
create policy blocks_own_insert on public.user_blocks for insert to authenticated
  with check (blocker_id = auth.uid());
drop policy if exists blocks_own_delete on public.user_blocks;
create policy blocks_own_delete on public.user_blocks for delete to authenticated
  using (blocker_id = auth.uid());

drop policy if exists reports_insert on public.reports;
create policy reports_insert on public.reports for insert to authenticated
  with check (reporter_id = auth.uid());
-- No select policy on reports: only you, in the dashboard, can read them.

revoke all on public.dm_conversations, public.dm_messages, public.user_blocks, public.reports from anon;
revoke all on public.dm_conversations, public.dm_messages, public.user_blocks, public.reports from authenticated;
grant select on public.dm_conversations to authenticated;
grant select, insert on public.dm_messages to authenticated;
grant select, insert, delete on public.user_blocks to authenticated;
grant insert on public.reports to authenticated;

-- At most 20 messages a minute per sender.
create or replace function public.dm_rate_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.dm_messages
      where sender_id = new.sender_id and created_at > now() - interval '1 minute') >= 20 then
    raise exception 'slow down';
  end if;
  return new;
end $$;
drop trigger if exists dm_messages_rate on public.dm_messages;
create trigger dm_messages_rate before insert on public.dm_messages
  for each row execute function public.dm_rate_limit();

create or replace function public.dm_touch() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.dm_conversations set last_message_at = new.created_at where id = new.conversation_id;
  return new;
end $$;
drop trigger if exists dm_messages_touch on public.dm_messages;
create trigger dm_messages_touch after insert on public.dm_messages
  for each row execute function public.dm_touch();

-- Start (or reopen) a chat by username.
create or replace function public.start_dm(target text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  other uuid;
  a uuid;
  b uuid;
  cid uuid;
begin
  if me is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from public.profiles where id = me and username is not null) then
    raise exception 'username required';
  end if;
  select id into other from public.profiles where lower(username) = lower(coalesce(target, ''));
  if other is null then raise exception 'user not found'; end if;
  if other = me then raise exception 'cannot message yourself'; end if;
  if public.dm_blocked(me, other) then raise exception 'cannot message this user'; end if;
  a := least(me, other);
  b := greatest(me, other);
  insert into public.dm_conversations (user_a, user_b) values (a, b) on conflict (user_a, user_b) do nothing;
  select id into cid from public.dm_conversations where user_a = a and user_b = b;
  return cid;
end $$;

create or replace function public.mark_dm_read(conv uuid) returns void
language sql security definer set search_path = public as $$
  update public.dm_messages m set read_at = now()
  where m.conversation_id = conv and m.sender_id <> auth.uid() and m.read_at is null
    and exists (select 1 from public.dm_conversations c where c.id = conv and auth.uid() in (c.user_a, c.user_b));
$$;

-- Own public key + passphrase-encrypted private key backup (client-side encrypted blob).
create or replace function public.set_dm_keys(pub text, backup text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  update public.profiles set dm_public_key = pub, dm_key_backup = backup where id = auth.uid();
end $$;

create or replace function public.get_my_dm_keys() returns table (dm_public_key text, dm_key_backup text)
language sql security definer stable set search_path = public as $$
  select p.dm_public_key, p.dm_key_backup from public.profiles p where p.id = auth.uid();
$$;

-- Inbox: one row per conversation, newest first. Bodies are ciphertext; the app decrypts.
create or replace function public.dm_inbox()
returns table (conversation_id uuid, other_id uuid, other_username text, other_pk text,
               last_body text, last_nonce text, last_sender_pk text, last_recipient_pk text,
               last_at timestamptz, unread integer)
language sql security definer stable set search_path = public as $$
  select c.id,
         case when c.user_a = auth.uid() then c.user_b else c.user_a end,
         p.username, p.dm_public_key,
         lm.body, lm.nonce, lm.sender_pk, lm.recipient_pk,
         c.last_message_at,
         (select count(*)::int from public.dm_messages m
           where m.conversation_id = c.id and m.sender_id <> auth.uid() and m.read_at is null)
  from public.dm_conversations c
  join public.profiles p on p.id = case when c.user_a = auth.uid() then c.user_b else c.user_a end
  left join lateral (select m.body, m.nonce, m.sender_pk, m.recipient_pk from public.dm_messages m
                     where m.conversation_id = c.id order by m.created_at desc limit 1) lm on true
  where auth.uid() in (c.user_a, c.user_b)
    and not public.dm_blocked(c.user_a, c.user_b)
  order by c.last_message_at desc;
$$;

-- Public key of the other person in a conversation you belong to.
create or replace function public.dm_peer_key(conv uuid) returns text
language sql security definer stable set search_path = public as $$
  select p.dm_public_key from public.dm_conversations c
  join public.profiles p on p.id = case when c.user_a = auth.uid() then c.user_b else c.user_a end
  where c.id = conv and auth.uid() in (c.user_a, c.user_b);
$$;

revoke execute on function public.dm_blocked(uuid, uuid), public.dm_is_participant(uuid),
  public.start_dm(text), public.mark_dm_read(uuid), public.dm_inbox(),
  public.set_dm_keys(text, text), public.get_my_dm_keys(), public.dm_peer_key(uuid) from public, anon;
grant execute on function public.dm_blocked(uuid, uuid), public.dm_is_participant(uuid),
  public.start_dm(text), public.mark_dm_read(uuid), public.dm_inbox(),
  public.set_dm_keys(text, text), public.get_my_dm_keys(), public.dm_peer_key(uuid) to authenticated;
