-- Run in CI after 0026 and before 0027: a pre-existing Mia
-- conversation/message whose ids exceed 128 chars must not make
-- 0027 fail on the mia_messages -> mia_conversations foreign key.
insert into auth.users(id,email,email_confirmed_at) values
 ('40000000-0000-0000-0000-000000000099','sec-long-mia@example.invalid',now())
on conflict (id) do nothing;
insert into public.mia_conversations(id,user_id,title) values
 (repeat('m',200),'40000000-0000-0000-0000-000000000099','long id')
on conflict (id) do nothing;
insert into public.mia_messages(id,conversation_id,user_id,position,role,text)
values (repeat('x',200),repeat('m',200),
 '40000000-0000-0000-0000-000000000099',0,'user','hello')
on conflict (id) do nothing;
