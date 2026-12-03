-- Keep reads, verified credits and planner debits on the same account ledger.
-- The migration runner executes the cutover in one transaction.
lock table public.sandbox_wallet_entries in access exclusive mode;
lock table public.wallet_entries in share row exclusive mode;

insert into public.wallet_entries (id, owner, delta, receipt, created_at)
select id, owner, delta, receipt, created_at from public.sandbox_wallet_entries
on conflict (receipt) do nothing;

do $$
begin
  if exists (
    select 1 from public.sandbox_wallet_entries s
    left join public.wallet_entries w on w.receipt = s.receipt
    where w.owner is distinct from s.owner or w.delta is distinct from s.delta
  ) then
    raise exception 'Sandbox receipt conflicts with the account wallet';
  end if;
end $$;

-- Retain the original rows as a private archive. Legacy reads and privileged
-- inserts using the old public relation name now reach the canonical ledger.
alter table public.sandbox_wallet_entries set schema tati_private;
revoke all on tati_private.sandbox_wallet_entries from public, anon, authenticated, service_role;
create view public.sandbox_wallet_entries with (security_invoker = true) as
  select id, owner, delta, receipt, created_at from public.wallet_entries;
revoke all on public.sandbox_wallet_entries from public, anon, authenticated, service_role;
grant select on public.sandbox_wallet_entries to authenticated;

create table tati_private.qa_wallet_accounts (
  owner uuid primary key references public.travelers (id) on delete cascade,
  public_key text not null unique check (
    public_key ~ '^[A-Za-z0-9+/]{87}=$'
    and octet_length(decode(public_key, 'base64')) = 65
    and get_byte(decode(public_key, 'base64'), 0) = 4
  )
);
alter table tati_private.qa_wallet_accounts enable row level security;
revoke all on tati_private.qa_wallet_accounts from public, anon, authenticated, service_role;
revoke all on tati_private.apple_receipts from public, anon, authenticated;

create function public.qa_wallet_verification_keys(person uuid)
returns setof text language sql stable security definer set search_path = '' as $$
  select a.public_key from tati_private.qa_wallet_accounts a where a.owner = person;
$$;
revoke all on function public.qa_wallet_verification_keys(uuid) from public, anon, authenticated;
grant execute on function public.qa_wallet_verification_keys(uuid) to service_role;

-- Only the two verified-purchase entry points below can invoke this helper.
-- Xcode transaction numbers are scoped to the local test store and account.
create function tati_private.record_wallet_purchase(
  person uuid, sku text, store_environment text, store_transaction text, purchased_at timestamptz,
  verification_key text default null
) returns boolean language plpgsql security invoker set search_path = '' as $$
declare
  units integer;
  prior tati_private.apple_receipts%rowtype;
  entry_key text := case when store_environment = 'Xcode' then 'xcode:'
    else 'apple:' || store_environment || ':' end || store_transaction;
begin
  perform pg_advisory_xact_lock(hashtextextended(entry_key, 17));
  select * into prior from tati_private.apple_receipts a
    where a.environment = store_environment and a.transaction_id = store_transaction;
  if found then
    if prior.owner is distinct from person or prior.product_id is distinct from sku then
      return false;
    end if;
    return exists (
      select 1 from public.wallet_entries w
      where w.receipt = entry_key and w.owner = person and w.delta = prior.diamonds
        and (store_environment <> 'Xcode'
          or date_trunc('second', w.created_at) = date_trunc('second', purchased_at))
    );
  end if;

  if store_environment in ('Sandbox', 'Xcode') then
    perform 1 from tati_private.qa_wallet_accounts a where a.owner = person
      and (verification_key is null or a.public_key = verification_key) for share;
    if not found then return false; end if;
  end if;

  select diamonds into strict units from public.recharge_tiers where product_id = sku and diamonds > 0;
  insert into tati_private.apple_receipts (environment, transaction_id, owner, product_id, diamonds)
    values (store_environment, store_transaction, person, sku, units);
  insert into public.wallet_entries (owner, delta, receipt, created_at)
    values (person, units, entry_key, purchased_at);
  return true;
end $$;
revoke all on function tati_private.record_wallet_purchase(uuid,text,text,text,timestamptz,text)
  from public, anon, authenticated, service_role;

create or replace function public.credit_verified_purchase(person uuid, sku text, apple_id text, environment text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if environment is null or environment not in ('Production', 'Sandbox')
     or person is null or nullif(apple_id, '') is null or nullif(sku, '') is null then
    raise exception 'Invalid verified purchase';
  end if;
  return tati_private.record_wallet_purchase(person, sku, environment, apple_id, now());
end $$;
revoke all on function public.credit_verified_purchase(uuid,text,text,text) from public, anon, authenticated;
grant execute on function public.credit_verified_purchase(uuid,text,text,text) to service_role;

-- The trusted QA verifier supplies the account, transaction, product and date.
-- The database selects the Diamond amount from the same seven-tier catalog.
create function public.credit_verified_xcode_purchase(
  person uuid, sku text, transaction_id text, purchased_at timestamptz, verification_key text default null
)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if transaction_id is null or transaction_id !~ '^(0|[1-9][0-9]{0,19})$'
     or purchased_at is null or not isfinite(purchased_at) or nullif(sku, '') is null then
    return false;
  end if;
  return tati_private.record_wallet_purchase(person, sku, 'Xcode', person::text || ':' || transaction_id,
    purchased_at, verification_key);
end $$;
revoke all on function public.credit_verified_xcode_purchase(uuid,text,text,timestamptz,text) from public, anon, authenticated;
grant execute on function public.credit_verified_xcode_purchase(uuid,text,text,timestamptz,text) to service_role;

-- Existing clients may continue to send their former environment argument.
create or replace function public.diamond_wallet(wallet_environment text default null)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with recent as (
    select id, delta, created_at from public.wallet_entries
    where owner = (select auth.uid()) order by created_at desc, id desc limit 50
  )
  select jsonb_build_object(
    'balance', (select coalesce(sum(delta), 0) from public.wallet_entries where owner = (select auth.uid())),
    'activity', (select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc, r.id desc), '[]'::jsonb) from recent r)
  );
$$;
revoke all on function public.diamond_wallet(text) from public, anon;
grant execute on function public.diamond_wallet(text) to authenticated;
