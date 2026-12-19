-- Versioned endpoint preserves the deletion contract of installed older clients.
-- Immediate self-deletion. Requires a session created in the last ten minutes.
-- Refreshing an old access token does not satisfy this requirement.
begin;
create or replace function public.delete_account_now()
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  session_id text := auth.jwt() ->> 'session_id';
begin
  if caller is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if not exists (
    select 1 from auth.sessions s
    where s.user_id = caller and s.id::text = session_id
      and s.created_at > now() - interval '10 minutes'
  ) then
    raise exception 'reauthentication_required' using errcode = '42501';
  end if;
  delete from auth.users where id = caller;
end;
$$;
revoke all on function public.delete_account_now() from public, anon;
grant execute on function public.delete_account_now() to authenticated;
notify pgrst, 'reload schema';
commit;
