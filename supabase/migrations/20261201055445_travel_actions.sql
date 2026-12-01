create table tati_private.request_limits(key text primary key, started timestamptz not null, total integer not null);
create function public.travel_limit(limit_key text, maximum integer, seconds integer) returns boolean language plpgsql security definer set search_path='' as $$
declare n integer;
begin
 insert into tati_private.request_limits as r values(limit_key,now(),1)
 on conflict(key) do update set total=case when r.started+make_interval(secs=>seconds)<now() then 1 else r.total+1 end,
 started=case when r.started+make_interval(secs=>seconds)<now() then now() else r.started end returning total into n;
 return n<=maximum;
end $$;
revoke all on function public.travel_limit(text,integer,integer) from public,anon,authenticated;
grant execute on function public.travel_limit(text,integer,integer) to service_role;
create function public.clip_counts() returns table(post uuid,likes bigint,discussions bigint)
language sql stable security definer set search_path='' as $$
 select p.id,(select count(*) from public.reactions r where r.post=p.id and r.kind='like' and tati_private.can_see(r.owner)),(select count(*) from public.comments c where c.post=p.id and tati_private.can_see(c.owner))
 from public.posts p where p.status='published' and tati_private.can_see(p.owner)
$$;
revoke all on function public.clip_counts() from public;
grant execute on function public.clip_counts() to anon,authenticated;
create table public.gift_receipts(id uuid primary key, owner uuid not null references public.travelers on delete cascade, post uuid not null references public.posts on delete cascade, gift text not null, quantity integer not null, created_at timestamptz not null default now());
alter table public.gift_receipts enable row level security;
revoke all on public.gift_receipts from anon,authenticated;
grant select on public.gift_receipts to authenticated;
create policy personal_gifts on public.gift_receipts for select to authenticated using(owner=auth.uid());
create function public.send_travel_gift(work uuid,item text,amount integer,operation uuid) returns void language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); receiver uuid; price integer; owned integer; cost integer;
begin
 if who is null or amount not between 1 and 99 or item not in('Heart','Crown','Music','Guitar','Chest','Car','Unicorn','Cake') then raise exception 'Invalid gift'; end if;
 perform pg_advisory_xact_lock(hashtextextended(who::text,0));
 if exists(select 1 from public.gift_receipts where id=operation and owner=who) then return; end if;
 select owner into receiver from public.posts where id=work and status='published' and tati_private.can_see(owner);
 if receiver is null or receiver=who then raise exception 'This work cannot receive gifts'; end if;
 select quantity into owned from public.inventory where owner=who and gift=item;
 price:=case when item in('Heart','Crown','Music','Guitar') then 50 else 100 end;
 cost:=greatest(0,amount-coalesce(owned,0))*price;
 if cost>(select coalesce(sum(delta),0) from public.wallet_entries where owner=who) then raise exception 'Insufficient Diamonds'; end if;
 update public.inventory set quantity=greatest(0,quantity-amount) where owner=who and gift=item;
 if cost>0 then insert into public.wallet_entries(owner,delta,receipt) values(who,-cost,operation::text);end if;
 insert into public.gift_receipts values(operation,who,work,item,amount,now());
 insert into public.inventory as i values(receiver,item,amount) on conflict(owner,gift) do update set quantity=i.quantity+excluded.quantity;
 insert into public.activity(owner,actor,post,kind,body) values(receiver,who,work,'gift','You received a gift on your post.');
end $$;
revoke all on function public.send_travel_gift(uuid,text,integer,uuid) from public,anon;
grant execute on function public.send_travel_gift(uuid,text,integer,uuid) to authenticated;
