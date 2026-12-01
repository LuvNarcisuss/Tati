insert into public.recharge_tiers (slot, product_id, diamonds, price) values
  (1, 'xezjmvpnojlrxfkj',   400,  0.99),
  (2, 'gjvkxgupcqcqznle',   800,  1.99),
  (3, 'isgdqzvyrowavltm',  2450,  4.99),
  (4, 'lxoeqgjdqbpkbznm',  5150,  9.99),
  (5, 'apflzmlghgbximjn', 10800, 19.99),
  (6, 'scvepzsnvmyoqhlg', 29400, 49.99),
  (7, 'tjeznrsizfvesati', 63700, 99.99)
on conflict (slot) do update set
  product_id = excluded.product_id, diamonds = excluded.diamonds, price = excluded.price;

create table public.sandbox_wallet_entries (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references public.travelers on delete cascade,
  delta integer not null check (delta > 0),
  receipt text not null unique,
  created_at timestamptz not null default now()
);
alter table public.sandbox_wallet_entries enable row level security;
revoke all on public.sandbox_wallet_entries from public, anon, authenticated;
grant select on public.sandbox_wallet_entries to authenticated;
create policy read_own_sandbox_wallet on public.sandbox_wallet_entries
  for select to authenticated using (owner = (select auth.uid()));
create index sandbox_wallet_owner_time on public.sandbox_wallet_entries (owner, created_at desc, id desc);
create index wallet_owner_time on public.wallet_entries (owner, created_at desc, id desc);

create or replace function public.credit_verified_purchase(person uuid, sku text, apple_id text, environment text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  units integer;
  prior tati_private.apple_receipts%rowtype;
  receipt_key text := 'apple:' || environment || ':' || apple_id;
begin
  if environment is null or environment not in ('Production','Sandbox') then
    raise exception 'Unsupported purchase environment';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(receipt_key, 17));
  select * into prior from tati_private.apple_receipts a
    where a.environment = credit_verified_purchase.environment and a.transaction_id = apple_id;
  if found then return prior.owner = person and prior.product_id = sku; end if;

  select diamonds into strict units from public.recharge_tiers where product_id = sku and diamonds > 0;
  insert into tati_private.apple_receipts (environment, transaction_id, owner, product_id, diamonds)
    values (environment, apple_id, person, sku, units);
  if environment = 'Production' then
    insert into public.wallet_entries (owner, delta, receipt) values (person, units, receipt_key);
  else
    insert into public.sandbox_wallet_entries (owner, delta, receipt) values (person, units, receipt_key);
  end if;
  return true;
end $$;
revoke all on function public.credit_verified_purchase(uuid,text,text,text) from public, anon, authenticated;
grant execute on function public.credit_verified_purchase(uuid,text,text,text) to service_role;

-- RLS and the authenticated session scope both branches. Compute the balance over
-- the entire ledger independently of the size of the recent activity window.
create function public.diamond_wallet(wallet_environment text)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with entries as (
    select id, delta, created_at from public.wallet_entries
      where wallet_environment = 'Production' and owner = (select auth.uid())
    union all
    select id, delta, created_at from public.sandbox_wallet_entries
      where wallet_environment = 'Sandbox' and owner = (select auth.uid())
  ), recent as (
    select id, delta, created_at from entries order by created_at desc, id desc limit 50
  )
  select jsonb_build_object(
    'balance', (select coalesce(sum(delta), 0) from entries),
    'activity', (select coalesce(jsonb_agg(to_jsonb(r) order by created_at desc, id desc), '[]'::jsonb) from recent r)
  );
$$;
revoke all on function public.diamond_wallet(text) from public, anon;
grant execute on function public.diamond_wallet(text) to authenticated;
