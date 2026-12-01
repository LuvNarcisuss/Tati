create table public.private_calls(
 id uuid primary key, caller uuid not null references public.travelers on delete cascade,
 recipient uuid not null references public.travelers on delete cascade,
 state text not null check(state in('ringing','answered','ended','declined')), offer text,answer text,
 created_at timestamptz not null default now(),expires_at timestamptz not null,check(caller<>recipient)
);
alter table public.private_calls enable row level security;
revoke all on public.private_calls from public,anon,authenticated;
grant select on public.private_calls to authenticated;
create policy read_call on public.private_calls for select to authenticated using(auth.uid() in(caller,recipient) and tati_private.can_see(case when caller=auth.uid() then recipient else caller end));
create index on public.private_calls(recipient,expires_at);
create index on public.private_calls(caller,expires_at);
create function public.update_travel_call(operation text,call_id uuid,peer uuid default null,description text default null) returns void language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); existing public.private_calls%rowtype;
begin
 if who is null then raise exception 'Sign in'; end if;
 if operation='invite' then
  if peer is null or peer=who or not tati_private.can_see(peer) or length(description) not between 1 and 80000 or description is null then raise exception 'Unavailable';end if;
  perform pg_advisory_xact_lock(hashtextextended(least(who,peer)::text,82));perform pg_advisory_xact_lock(hashtextextended(greatest(who,peer)::text,82));
  delete from public.private_calls where expires_at<now();
  if exists(select 1 from public.private_calls where state in('answered','ringing') and (caller in(who,peer) or recipient in(who,peer))) then raise exception 'Busy';end if;
  if not public.travel_limit('call:'||who::text,25,3600) then raise exception 'Please try later';end if;
  insert into public.private_calls(id,caller,recipient,state,offer,expires_at) values(call_id,who,peer,'ringing',description,now()+interval '45 seconds');
  return;
 end if;
 select * into strict existing from public.private_calls where id=call_id and who in(caller,recipient) for update;
 if operation='answer' and existing.recipient=who and existing.state='ringing' and existing.expires_at>now() and tati_private.can_see(existing.caller) and length(description) between 1 and 80000 then
  update public.private_calls set state='answered',answer=description,expires_at=now()+interval '2 hours' where id=call_id;
 elsif operation in ('end','decline') then
  update public.private_calls set state=case when operation='decline' and who=recipient then 'declined' else 'ended' end,offer=null,answer=null,expires_at=now()+interval '1 minute' where id=call_id;
 else raise exception 'Call unavailable';
 end if;
end $$;
revoke all on function public.update_travel_call(text,uuid,uuid,text) from public,anon;
grant execute on function public.update_travel_call(text,uuid,uuid,text) to authenticated;
alter publication supabase_realtime add table public.private_calls;
