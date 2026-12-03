create function tati_private.renew_travel_call(call_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  update public.private_calls as c
  set expires_at = greatest(c.expires_at, now() + interval '45 seconds')
  where c.id = call_id
    and c.caller = (select auth.uid())
    and c.state = 'ringing'
    and c.expires_at > now()
    and public.can_contact(c.recipient);
  return found;
end
$$;

create function public.renew_travel_call(call_id uuid) returns boolean
language sql security invoker set search_path = '' as $$
  select tati_private.renew_travel_call(call_id)
$$;

revoke all on function tati_private.renew_travel_call(uuid), public.renew_travel_call(uuid)
  from public, anon;
grant execute on function tati_private.renew_travel_call(uuid), public.renew_travel_call(uuid)
  to authenticated;
