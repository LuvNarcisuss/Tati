-- Xcode can reissue a transaction number after resetting its local store.
-- New receipt keys include the original UTC purchase time at signed millisecond precision.
create or replace function public.credit_verified_xcode_purchase(
  person uuid, sku text, transaction_id text, purchased_at timestamptz, verification_key text default null
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  legacy_transaction text := person::text || ':' || transaction_id;
  legacy_date timestamptz;
  signed_date timestamptz := date_trunc('milliseconds', purchased_at);
  store_transaction text;
begin
  if person is null or transaction_id is null or transaction_id !~ '^(0|[1-9][0-9]{0,19})$'
     or purchased_at is null or not isfinite(purchased_at) or nullif(sku, '') is null then
    return false;
  end if;

  -- Serialize against the previous verifier, which locked this exact identifier.
  perform pg_advisory_xact_lock(hashtextextended('xcode:' || legacy_transaction, 17));
  select w.created_at into legacy_date
    from tati_private.apple_receipts a
    left join public.wallet_entries w on w.receipt = 'xcode:' || legacy_transaction
      and w.owner = a.owner and w.delta = a.diamonds
    where a.environment = 'Xcode' and a.transaction_id = legacy_transaction;
  if found then
    if legacy_date is null then return false; end if;
    -- Legacy imports can have only second precision. Verify the original SKU
    -- and ledger row on a replay without generating a second receipt.
    if date_trunc('second', legacy_date) = date_trunc('second', signed_date) then
      return tati_private.record_wallet_purchase(person, sku, 'Xcode', legacy_transaction, signed_date, verification_key);
    end if;
  end if;

  store_transaction := legacy_transaction || ':' ||
    to_char(signed_date at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
  return tati_private.record_wallet_purchase(person, sku, 'Xcode', store_transaction, signed_date, verification_key);
end $$;
revoke all on function public.credit_verified_xcode_purchase(uuid,text,text,timestamptz,text) from public, anon, authenticated;
grant execute on function public.credit_verified_xcode_purchase(uuid,text,text,timestamptz,text) to service_role;
