alter function public.clip_counts() set schema tati_private;
create function public.clip_counts() returns table(post uuid,likes bigint,discussions bigint) language sql stable security invoker set search_path='' as $$select * from tati_private.clip_counts()$$;
alter function public.send_travel_gift(uuid,text,integer,uuid) set schema tati_private;
create function public.send_travel_gift(work uuid,item text,amount integer,operation uuid) returns void language sql security invoker set search_path='' as $$select tati_private.send_travel_gift(work,item,amount,operation)$$;
alter function public.update_travel_call(text,uuid,uuid,text) set schema tati_private;
create function public.update_travel_call(operation text,call_id uuid,peer uuid default null,description text default null) returns void language sql security invoker set search_path='' as $$select tati_private.update_travel_call(operation,call_id,peer,description)$$;
revoke all on function public.clip_counts() from public;
revoke all on function public.send_travel_gift(uuid,text,integer,uuid),public.update_travel_call(text,uuid,uuid,text) from public,anon;
grant execute on function public.clip_counts() to anon,authenticated;
grant execute on function public.send_travel_gift(uuid,text,integer,uuid),public.update_travel_call(text,uuid,uuid,text) to authenticated;
alter table public.messages add column read_at timestamptz;
alter table public.activity add column read_at timestamptz;
grant update(read_at) on public.messages,public.activity to authenticated;
create policy mark_received_messages on public.messages for update to authenticated using(recipient=auth.uid() and tati_private.can_see(owner)) with check(recipient=auth.uid());
create or replace function tati_private.new_traveler() returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.travelers(id) values(new.id);
 if new.raw_user_meta_data->>'accepted_revision'='tati-2026-12-01' then
  insert into public.consents(owner,revision) values(new.id,'tati-2026-12-01');
 end if;
 return new;
end $$;
