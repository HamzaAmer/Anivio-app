-- Run after bootstrap.sql and all migrations (incl. 0027) in an
-- isolated test database. All fixtures roll back.
begin;
insert into auth.users(id,email,email_confirmed_at) values
 ('40000000-0000-0000-0000-000000000001','sec-host@example.invalid',now()),
 ('40000000-0000-0000-0000-000000000002','sec-member@example.invalid',now()),
 ('40000000-0000-0000-0000-000000000003','sec-outsider@example.invalid',now());
insert into public.profiles(id,display_name) values
 ('40000000-0000-0000-0000-000000000001','Host'),
 ('40000000-0000-0000-0000-000000000002','Member'),
 ('40000000-0000-0000-0000-000000000003','Outsider')
on conflict (id) do update set display_name = excluded.display_name;
insert into public.rooms(id,host_id,title,code,is_public,expires_at) values
 ('50000000-0000-0000-0000-000000000001',
  '40000000-0000-0000-0000-000000000001','Public room','PUBSEC123',true,
  now() + interval '1 day');
insert into public.room_messages(room_id,user_id,body) values
 ('50000000-0000-0000-0000-000000000001',
  '40000000-0000-0000-0000-000000000001','host message');
insert into public.user_blocks(blocker_id,blocked_id) values
 ('40000000-0000-0000-0000-000000000001',
  '40000000-0000-0000-0000-000000000002');

-- Outsider: public room is listable, its chat is not readable or
-- writable, and block state between two other users is not visible.
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000003',true);
do $$begin
 if not exists(select 1 from public.rooms where code='PUBSEC123') then
   raise exception 'Public room not listable';
 end if;
 if exists(select 1 from public.room_messages
           where room_id='50000000-0000-0000-0000-000000000001') then
   raise exception 'Public-room chat readable by non-member';
 end if;
 begin
   insert into public.room_messages(room_id,user_id,body) values
     ('50000000-0000-0000-0000-000000000001',auth.uid(),'intruder');
   raise exception 'Non-member wrote to room chat';
 exception when insufficient_privilege then null;
 end;
 if public.dm_blocked('40000000-0000-0000-0000-000000000001',
                      '40000000-0000-0000-0000-000000000002') then
   raise exception 'Third party could probe block state';
 end if;
 -- Arbitrary avatar URL (tracking pixel) is rejected; own storage
 -- reference and preset are accepted.
 begin
   update public.profiles set avatar_url='https://tracker.example/p.png'
   where id=auth.uid();
   raise exception 'External avatar URL accepted';
 exception when invalid_parameter_value then null;
 end;
 begin
   update public.profiles
   set avatar_url='anivio-avatar-storage:40000000-0000-0000-0000-000000000001/avatar.png'
   where id=auth.uid();
   raise exception 'Another user''s avatar reference accepted';
 exception when invalid_parameter_value then null;
 end;
 update public.profiles
 set avatar_url='anivio-avatar-storage:40000000-0000-0000-0000-000000000003/avatar.png?v=1'
 where id=auth.uid();
 -- Spam: five posts a minute pass, the sixth is refused, and a
 -- client-set future timestamp is overwritten by server time.
 insert into public.posts(user_id,body,created_at)
 values (auth.uid(),'post 1',now() + interval '10 years');
 if exists(select 1 from public.posts where user_id=auth.uid()
           and created_at > now() + interval '1 minute') then
   raise exception 'Client-set post timestamp survived';
 end if;
 for i in 2..5 loop
   insert into public.posts(user_id,body) values (auth.uid(),'post '||i);
 end loop;
 begin
   insert into public.posts(user_id,body) values (auth.uid(),'post 6');
   raise exception 'Sixth post in a minute accepted';
 exception when raise_exception then
   if sqlerrm <> 'rate_limit_exceeded' then raise; end if;
 end;
end$$;
reset role;

-- Member: joining a public room grants chat; renaming to somebody
-- else is re-stamped; like toggling notifies the owner once.
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000002',true);
insert into public.room_members(room_id,user_id) values
 ('50000000-0000-0000-0000-000000000001',auth.uid());
do $$begin
 if not exists(select 1 from public.room_messages
               where room_id='50000000-0000-0000-0000-000000000001') then
   raise exception 'Member cannot read room chat';
 end if;
 if not public.dm_blocked('40000000-0000-0000-0000-000000000001',
                           auth.uid()) then
   raise exception 'Party to a block cannot see it';
 end if;
end$$;
insert into public.room_messages(room_id,user_id,body) values
 ('50000000-0000-0000-0000-000000000001',auth.uid(),'member message');
update public.room_members set display_name='Host'
where room_id='50000000-0000-0000-0000-000000000001' and user_id=auth.uid();
do $$begin
 if exists(select 1 from public.room_members
           where user_id=auth.uid() and display_name='Host') then
   raise exception 'Member renamed themselves to the host';
 end if;
end$$;
insert into public.posts(id,user_id,body) values
 ('60000000-0000-0000-0000-000000000001',auth.uid(),'member post');
reset role;
insert into public.posts(id,user_id,body) values
 ('60000000-0000-0000-0000-000000000002',
  '40000000-0000-0000-0000-000000000001','host post');
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000002',true);
insert into public.post_likes(post_id,user_id) values
 ('60000000-0000-0000-0000-000000000002',auth.uid());
delete from public.post_likes
where post_id='60000000-0000-0000-0000-000000000002' and user_id=auth.uid();
insert into public.post_likes(post_id,user_id) values
 ('60000000-0000-0000-0000-000000000002',auth.uid());
reset role;
do $$begin
 if (select count(*) from public.notifications
     where user_id='40000000-0000-0000-0000-000000000001'
       and kind='like'
       and post_id='60000000-0000-0000-0000-000000000002') <> 1 then
   raise exception 'Like toggling minted repeat notifications';
 end if;
end$$;

-- Rewards are server-verified.
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000002',true);
do $$
declare r jsonb;
begin
 r := public.rewards_earn('episode','123:3');
 if (r->>'earned')::int <> 0 or r->>'unverified' <> 'true' then
   raise exception 'Unverified episode claim paid: %', r;
 end if;
 r := public.rewards_earn('complete','123');
 if (r->>'earned')::int <> 0 or r->>'unverified' <> 'true' then
   raise exception 'Unverified completion claim paid: %', r;
 end if;
 r := public.rewards_earn('comment','anything');
 if (r->>'earned')::int <> 5 then
   raise exception 'Real comment did not earn: %', r;
 end if;
 r := public.rewards_earn('comment','anything-else');
 if (r->>'earned')::int <> 0 then
   raise exception 'Same comment paid twice: %', r;
 end if;
end$$;
reset role;
insert into public.app_profiles(id,user_id,name,avatar_key) values
 ('70000000-0000-0000-0000-000000000002',
  '40000000-0000-0000-0000-000000000002','Member','a00')
on conflict (id) do nothing;
insert into public.progress(user_id,profile_id,media_id,kind,position) values
 ('40000000-0000-0000-0000-000000000002',
  '70000000-0000-0000-0000-000000000002',123,'episode','3');
insert into public.library_entries
  (user_id,profile_id,media_id,media_type,title,status)
values ('40000000-0000-0000-0000-000000000002',
  '70000000-0000-0000-0000-000000000002',123,'ANIME','Test','completed');
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000002',true);
do $$
declare r jsonb;
begin
 r := public.rewards_earn('episode','123:3');
 if (r->>'earned')::int <> 10 then
   raise exception 'Verified episode did not earn: %', r;
 end if;
 r := public.rewards_earn('episode','123:3');
 if (r->>'earned')::int <> 0 then
   raise exception 'Same episode paid twice: %', r;
 end if;
 r := public.rewards_earn('complete','123');
 if (r->>'earned')::int <> 50 then
   raise exception 'Verified completion did not earn: %', r;
 end if;
end$$;
reset role;

-- Expired room: chat closes and code join returns nothing.
update public.rooms set created_at = now() - interval '2 days',
  expires_at = now() - interval '1 minute'
where id='50000000-0000-0000-0000-000000000001';
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000002',true);
do $$begin
 if exists(select 1 from public.room_messages
           where room_id='50000000-0000-0000-0000-000000000001') then
   raise exception 'Expired room chat still readable';
 end if;
 if exists(select 1 from public.join_room_by_code('PUBSEC123')) then
   raise exception 'Expired room joined by code';
 end if;
end$$;
reset role;

-- Avatar storage: canonical path only, object list not enumerable.
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000003',true);
do $$begin
 begin
   insert into storage.objects(bucket_id,name) values
     ('avatars','40000000-0000-0000-0000-000000000003/evil.png');
   raise exception 'Non-canonical avatar path accepted';
 exception when invalid_parameter_value then null;
 end;
end$$;
insert into storage.objects(bucket_id,name) values
 ('avatars','40000000-0000-0000-0000-000000000003/avatar.png');
reset role;
set local role anon;
do $$begin
 if exists(select 1 from storage.objects where bucket_id='avatars') then
   raise exception 'Avatar objects enumerable anonymously';
 end if;
end$$;
reset role;

-- 0028: owner can see own avatar object (upsert), others cannot;
-- like dedupe survives a rename; start_dm limits new chats only.
reset role;
update public.profiles set username='sec_member'
where id='40000000-0000-0000-0000-000000000002';
update public.profiles set username='sec_outsider'
where id='40000000-0000-0000-0000-000000000003';
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000003',true);
do $$begin
 if not exists(select 1 from storage.objects
               where bucket_id='avatars'
                 and name='40000000-0000-0000-0000-000000000003/avatar.png') then
   raise exception 'Owner cannot see own avatar object (upsert breaks)';
 end if;
end$$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000002',true);
do $$begin
 if exists(select 1 from storage.objects where bucket_id='avatars') then
   raise exception 'Avatar objects enumerable by another user';
 end if;
 -- Like, rename, unlike, re-like: still one notification.
 insert into public.post_likes(post_id,user_id)
 values ('60000000-0000-0000-0000-000000000002',auth.uid())
 on conflict do nothing;
 delete from public.post_likes
 where post_id='60000000-0000-0000-0000-000000000002' and user_id=auth.uid();
end$$;
reset role;
update public.profiles set display_name='Renamed Member'
where id='40000000-0000-0000-0000-000000000002';
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000002',true);
insert into public.post_likes(post_id,user_id)
values ('60000000-0000-0000-0000-000000000002',auth.uid());
reset role;
do $$begin
 if (select count(*) from public.notifications
     where kind='like'
       and post_id='60000000-0000-0000-0000-000000000002'
       and actor_id='40000000-0000-0000-0000-000000000002') <> 1 then
   raise exception 'Rename defeated like-notification dedupe';
 end if;
end$$;
-- start_dm: first new chat counts, reopening does not.
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '40000000-0000-0000-0000-000000000002',true);
select public.start_dm('sec_outsider');
select public.start_dm('sec_outsider');
reset role;
do $$begin
 if (select count(*) from public.security_rate_events
     where user_id='40000000-0000-0000-0000-000000000002'
       and action='start_dm') <> 1 then
   raise exception 'start_dm counted a reopened conversation';
 end if;
end$$;
-- Long Mia ids seeded before 0027 were hashed, stay linked, and
-- the conversation foreign key was restored.
do $$begin
 if not exists(select 1 from public.mia_conversations
               where id='h:'||md5(repeat('m',200))) then
   raise exception 'Long Mia conversation id not hashed by 0027';
 end if;
 if not exists(select 1 from public.mia_messages
               where id='h:'||md5(repeat('x',200))
                 and conversation_id='h:'||md5(repeat('m',200))) then
   raise exception 'Long Mia message id/conversation link broken by 0027';
 end if;
 if not exists(select 1 from pg_constraint con
               join pg_class rel on rel.oid=con.conrelid
               where rel.relname='mia_messages' and con.contype='f'
                 and exists(select 1 from pg_attribute att
                            where att.attrelid=rel.oid
                              and att.attname='conversation_id'
                              and att.attnum=any(con.conkey))) then
   raise exception 'Mia conversation foreign key not restored by 0027';
 end if;
end$$;
rollback;
