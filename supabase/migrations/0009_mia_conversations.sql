-- Anivio 0009: Mia conversations (user-owned history, instant delete).
-- File only, run it yourself in the Supabase SQL editor. Idempotent.
-- Until applied, the app keeps history on-device only and syncs later.
-- RLS: owner-only select/insert/update/delete. Delete cascades to
-- messages immediately; no soft-delete, no training/sharing use.

create table if not exists public.mia_conversations (
  id text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  title text not null default '',
  context jsonb,
  cap numeric,
  cap_medium text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists mia_conversations_user_idx
  on public.mia_conversations (user_id, updated_at desc);

create table if not exists public.mia_messages (
  id text primary key,
  conversation_id text not null references public.mia_conversations (id)
    on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  position int not null,
  role text not null check (role in ('user', 'mia')),
  text text not null,
  error boolean not null default false,
  reply jsonb,
  created_at timestamptz not null default now()
);
create index if not exists mia_messages_conversation_idx
  on public.mia_messages (conversation_id, position);

alter table public.mia_conversations enable row level security;
alter table public.mia_messages enable row level security;

drop policy if exists mia_conv_own on public.mia_conversations;
create policy mia_conv_own on public.mia_conversations
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

drop policy if exists mia_msg_own on public.mia_messages;
create policy mia_msg_own on public.mia_messages
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

revoke all on public.mia_conversations from anon;
revoke all on public.mia_messages from anon;
grant select, insert, update, delete on public.mia_conversations to authenticated;
grant select, insert, update, delete on public.mia_messages to authenticated;
