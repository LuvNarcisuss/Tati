create table public.planner_prices (
  options integer primary key check(options between 1 and 5),
  diamonds integer not null check(diamonds > 0)
);
insert into public.planner_prices values (1,10),(3,25),(5,35);
alter table public.planner_prices enable row level security;
revoke all on public.planner_prices from public,anon,authenticated;
grant select on public.planner_prices to authenticated,service_role;
create policy signed_in_planner_prices on public.planner_prices for select to authenticated using(true);

create table tati_private.planner_requests (
  owner uuid not null references public.travelers(id) on delete cascade,
  id uuid not null,
  question text not null check(char_length(question) between 1 and 3000),
  options integer not null,
  diamonds integer not null check(diamonds > 0),
  attempt uuid not null,
  lease_until timestamptz not null,
  answers jsonb,
  created_at timestamptz not null default now(),
  primary key(owner,id)
);
alter table tati_private.planner_requests enable row level security;
revoke all on tati_private.planner_requests from public,anon,authenticated;
create index planner_history_order on tati_private.planner_requests(owner,created_at desc) where answers is not null;
create index planner_active_holds on tati_private.planner_requests(owner,lease_until) where answers is null;

-- A short reservation prevents two concurrent generations from spending the same Diamonds.
create function tati_private.planner_operation(action text, person uuid, request_id uuid,
  attempt_id uuid, prompt text, option_count integer, quoted integer, result jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare prior tati_private.planner_requests; price integer; available bigint;
begin
  if person is null or request_id is null or attempt_id is null then raise exception 'Invalid request'; end if;
  perform pg_advisory_xact_lock(hashtextextended(person::text,0));
  select * into prior from tati_private.planner_requests where owner=person and id=request_id;
  if prior.id is not null then
    if prior.question is distinct from prompt or prior.options is distinct from option_count or prior.diamonds is distinct from quoted
      then return jsonb_build_object('state','conflict'); end if;
    if prior.answers is not null then return jsonb_build_object('state','complete','answers',prior.answers); end if;
  end if;
  if action='begin' then
    select diamonds into price from public.planner_prices where options=option_count;
    if price is null or price is distinct from quoted then return jsonb_build_object('state','price'); end if;
    if prior.lease_until > now() then return jsonb_build_object('state','busy'); end if;
    select coalesce(sum(delta),0) into available from public.wallet_entries where owner=person;
    select available-coalesce(sum(diamonds),0) into available from tati_private.planner_requests
      where owner=person and answers is null and lease_until>now();
    if available<price then return jsonb_build_object('state','insufficient'); end if;
    insert into tati_private.planner_requests(owner,id,question,options,diamonds,attempt,lease_until)
    values(person,request_id,prompt,option_count,price,attempt_id,now()+interval '3 minutes')
    on conflict(owner,id) do update set attempt=excluded.attempt,lease_until=excluded.lease_until;
    return jsonb_build_object('state','ready');
  end if;
  if prior.id is null or prior.attempt<>attempt_id then return jsonb_build_object('state','expired'); end if;
  if action='release' then
    delete from tati_private.planner_requests where owner=person and id=request_id;
    return jsonb_build_object('state','released');
  end if;
  if action<>'complete' or prior.lease_until<=now() then return jsonb_build_object('state','expired'); end if;
  if jsonb_typeof(result) is distinct from 'array' or jsonb_array_length(result)<>prior.options then raise exception 'Incomplete alternatives'; end if;
  if exists(select 1 from jsonb_array_elements(result) a where
    nullif(btrim(a->>'title'),'') is null or nullif(btrim(a->>'body'),'') is null or (a->>'id')::uuid is null)
    or (select count(distinct lower(btrim(a->>'body'))) from jsonb_array_elements(result) a)<>prior.options
    then raise exception 'Invalid alternatives'; end if;
  insert into public.wallet_entries(owner,delta,receipt) values(person,-prior.diamonds,'planner:'||person||':'||request_id);
  update tati_private.planner_requests set answers=result where owner=person and id=request_id;
  return jsonb_build_object('state','complete','answers',result);
end $$;
create function public.planner_operation(action text, person uuid, request_id uuid,
  attempt_id uuid, prompt text, option_count integer, quoted integer, result jsonb default null)
returns jsonb language sql security invoker set search_path='' as $$
  select tati_private.planner_operation(action,person,request_id,attempt_id,prompt,option_count,quoted,result)
$$;
revoke all on function public.planner_operation(text,uuid,uuid,uuid,text,integer,integer,jsonb),
  tati_private.planner_operation(text,uuid,uuid,uuid,text,integer,integer,jsonb) from public,anon,authenticated;
grant execute on function public.planner_operation(text,uuid,uuid,uuid,text,integer,integer,jsonb),
  tati_private.planner_operation(text,uuid,uuid,uuid,text,integer,integer,jsonb) to service_role;

-- Paid answers remain recoverable after a lost response, a restart or use of another device.
create function tati_private.planner_history() returns table(id uuid,question text,answers jsonb,created_at timestamptz)
language sql stable security definer set search_path='' as $$
 select p.id,p.question,p.answers,p.created_at from tati_private.planner_requests p
 where p.owner=(select auth.uid()) and p.answers is not null
$$;
create function public.planner_history() returns table(id uuid,question text,answers jsonb,created_at timestamptz)
language sql stable security invoker set search_path='' as $$ select * from tati_private.planner_history() $$;
revoke all on function public.planner_history(),tati_private.planner_history() from public,anon;
grant execute on function public.planner_history(),tati_private.planner_history() to authenticated;
