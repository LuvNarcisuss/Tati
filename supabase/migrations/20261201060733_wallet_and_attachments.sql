create table public.recharge_tiers (
 slot smallint primary key check(slot between 1 and 7),
 product_id text unique, diamonds integer check(diamonds>0), price numeric check(price>=0)
);
insert into public.recharge_tiers(slot) select generate_series(1,7);
alter table public.recharge_tiers enable row level security;
revoke all on public.recharge_tiers from anon,authenticated;
grant select on public.recharge_tiers to anon,authenticated;
create policy read_store_catalog on public.recharge_tiers for select using(true);
create table tati_private.apple_receipts (
 environment text not null, transaction_id text not null, owner uuid not null,
 product_id text not null, diamonds integer not null, primary key(environment,transaction_id)
);
create function public.credit_verified_purchase(person uuid,sku text,apple_id text,environment text) returns boolean
language plpgsql security definer set search_path='' as $$
declare units integer; prior tati_private.apple_receipts%rowtype;
begin
 if environment <> 'Production' then raise exception 'An isolated test ledger is required';end if;
 select diamonds into strict units from public.recharge_tiers where product_id=sku and diamonds>0;
 perform pg_advisory_xact_lock(hashtextextended(apple_id,17));
 select * into prior from tati_private.apple_receipts a where a.environment=credit_verified_purchase.environment and a.transaction_id=apple_id;
 if found then return prior.owner=person and prior.product_id=sku;end if;
 insert into tati_private.apple_receipts values(environment,apple_id,person,sku,units);
 insert into public.wallet_entries(owner,delta,receipt) values(person,units,'apple:'||environment||':'||apple_id);
 return true;
end $$;
revoke all on function public.credit_verified_purchase(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.credit_verified_purchase(uuid,text,text,text) to service_role;
alter table public.messages add column attachment text, add column media_kind text check(media_kind in ('photo','voice'));
alter table public.messages add constraint own_attachment check(
 (attachment is null and media_kind is null) or (attachment is not null and media_kind is not null and split_part(attachment,'/',1)=owner::text)
);
grant insert(attachment,media_kind) on public.messages to authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('chat-media','chat-media',false,10485760,array['image/jpeg','audio/mp4']);
create policy upload_my_attachment on storage.objects for insert to authenticated with check(bucket_id='chat-media' and (storage.foldername(name))[1]=auth.uid()::text);
create policy private_message_files on storage.objects for select to authenticated using(bucket_id='chat-media' and ((storage.foldername(name))[1]=auth.uid()::text or exists(select 1 from public.messages m where m.attachment=storage.objects.name and m.recipient=auth.uid())));
