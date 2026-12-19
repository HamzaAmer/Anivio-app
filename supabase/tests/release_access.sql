-- Run after bootstrap.sql and the migrations in an isolated test database.
-- All fixtures roll back.
begin;
do $$begin
 if public.delete_account() <> 'legacy-account-contract' then
   raise exception 'Legacy account deletion contract was changed';
 end if;
end$$;
insert into auth.users(id,email) values
 ('10000000-0000-0000-0000-000000000001','release-host@example.invalid'),
 ('10000000-0000-0000-0000-000000000002','release-guest@example.invalid');
insert into public.rooms(id,host_id,title,code,is_public) values
 ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','Private test','PRVTEST123',false);
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
do $$begin
 if exists(select 1 from public.rooms where code='PRVTEST123') then
   raise exception 'Private room exposed to outsider';
 end if;
 begin
   insert into public.room_members(room_id,user_id) values
     ('20000000-0000-0000-0000-000000000001',auth.uid());
   raise exception 'Private membership was accepted without the code';
 exception when insufficient_privilege then null;
 end;
end$$;
do $$begin
 for i in 1..3 loop perform public.join_room_by_code('BADCODE'); end loop;
end$$;
select public.join_room_by_code('PRVTEST123');
do $$begin
 if not exists(select 1 from public.rooms where code='PRVTEST123') then
   raise exception 'Code join did not grant room access';
 end if;
end$$;
reset role;
do $$begin
 if (select attempts from public.room_join_attempts
     where user_id='10000000-0000-0000-0000-000000000002') <> 4 then
   raise exception 'Failed room guesses did not count toward rate limit';
 end if;
end$$;
insert into auth.sessions(id,user_id,created_at) values
 ('30000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000002',now()-interval '1 day'),
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002',now());
set local role authenticated;
select set_config('request.jwt.claims','{"session_id":"30000000-0000-0000-0000-000000000001"}',true);
do $$begin
 begin
   perform public.delete_account_now();
   raise exception 'Old session could delete account';
 exception when insufficient_privilege then null;
 end;
end$$;
select set_config('request.jwt.claims','{"session_id":"30000000-0000-0000-0000-000000000002"}',true);
select public.delete_account_now();
reset role;
do $$begin
 if exists(select 1 from auth.users where id='10000000-0000-0000-0000-000000000002') then
   raise exception 'Fresh session did not delete its account';
 end if;
 if not exists(select 1 from auth.users where id='10000000-0000-0000-0000-000000000001') then
   raise exception 'Another account was deleted';
 end if;
 if exists(select 1 from public.room_members where user_id='10000000-0000-0000-0000-000000000002') then
   raise exception 'Membership did not cascade';
 end if;
end$$;
set local role anon;
do $$begin
 begin
   perform public.delete_account_now();
   raise exception 'Anonymous caller could invoke account deletion';
 exception when insufficient_privilege then null;
 end;
end$$;
rollback;
