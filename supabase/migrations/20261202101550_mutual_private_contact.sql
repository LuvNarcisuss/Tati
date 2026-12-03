create function public.can_contact(peer uuid) returns boolean
language sql stable security invoker set search_path = '' as $$
  select exists (
    select 1 from public.follows outgoing
    join public.follows incoming on incoming.owner = outgoing.target and incoming.target = outgoing.owner
    where outgoing.owner = (select auth.uid()) and outgoing.target = peer and tati_private.can_see(peer)
  )
$$;
revoke all on function public.can_contact(uuid) from public, anon;
grant execute on function public.can_contact(uuid) to authenticated;

alter policy send_message on public.messages with check (
  owner = (select auth.uid()) and public.can_contact(recipient) and (
    attachment is null or case cardinality(string_to_array(attachment, '/'))
      when 2 then true -- Previously released clients upload into the sender's own folder.
      when 3 then split_part(attachment, '/', 2) = recipient::text
      else false end
  )
);

alter policy upload_my_attachment on storage.objects with check (
  bucket_id = 'chat-media' and (storage.foldername(name))[1] = (select auth.uid())::text
  and cardinality(storage.foldername(name)) in (1, 2) and exists (
    select 1 from public.follows f where f.owner = (select auth.uid())
      and ((storage.foldername(name))[2] is null or (storage.foldername(name))[2] = f.target::text)
      and public.can_contact(f.target)
  )
);

-- A blocked sender must not be able to delete a delivered file hidden by message read policies.
create function tati_private.can_discard_attachment(object_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select (storage.foldername(object_name))[1] = (select auth.uid())::text
    and cardinality(storage.foldername(object_name)) = 2 and not exists (
      select 1 from public.messages m where m.owner = (select auth.uid()) and m.attachment = object_name
    )
$$;
revoke all on function tati_private.can_discard_attachment(text) from public, anon;
grant execute on function tati_private.can_discard_attachment(text) to authenticated;
create policy discard_unsent_attachment on storage.objects for delete to authenticated
  using (bucket_id = 'chat-media' and tati_private.can_discard_attachment(name));

create or replace function tati_private.update_travel_call(
  operation text, call_id uuid, peer uuid default null, description text default null
) returns void language plpgsql security definer set search_path = '' as $$
declare
  who uuid := auth.uid();
  existing public.private_calls%rowtype;
  follow_count integer;
begin
  if who is null then raise exception 'Sign in'; end if;
  if operation = 'invite' then
    if not public.can_contact(peer) then raise exception 'Follow each other to message or call.'; end if;
    if description is null or length(description) not between 1 and 80000 then raise exception 'Unavailable'; end if;
    perform pg_advisory_xact_lock(hashtextextended(least(who, peer)::text, 82));
    perform pg_advisory_xact_lock(hashtextextended(greatest(who, peer)::text, 82));
    -- Serialize invitation creation with the unfollow trigger, including concurrent deletes.
    select count(*) into follow_count from (
      select f.owner from public.follows f
      where (f.owner = who and f.target = peer) or (f.owner = peer and f.target = who)
      order by f.owner for key share
    ) locked_follows;
    if follow_count <> 2 then raise exception 'Follow each other to message or call.'; end if;

    delete from public.private_calls where expires_at < now();
    if exists (
      select 1 from public.private_calls where state in ('answered', 'ringing')
      and (caller in (who, peer) or recipient in (who, peer))
    ) then raise exception 'Busy'; end if;
    if not public.travel_limit('call:' || who::text, 25, 3600) then raise exception 'Please try later'; end if;
    insert into public.private_calls(id, caller, recipient, state, offer, expires_at)
      values (call_id, who, peer, 'ringing', description, now() + interval '45 seconds');
    return;
  end if;

  select * into strict existing from public.private_calls
    where id = call_id and who in (caller, recipient) for update;
  if operation = 'answer' then
    if existing.recipient <> who then raise exception 'Call unavailable'; end if;
    if not public.can_contact(existing.caller) then raise exception 'Follow each other to message or call.'; end if;
    if existing.state <> 'ringing' or existing.expires_at <= now() or description is null
       or length(description) not between 1 and 80000 then raise exception 'Call unavailable'; end if;
    update public.private_calls set state = 'answered', answer = description, expires_at = now() + interval '2 hours'
      where id = call_id;
  elsif operation in ('end', 'decline') then
    update public.private_calls set state = case when operation = 'decline' and who = recipient then 'declined' else 'ended' end,
      offer = null, answer = null, expires_at = now() + interval '1 minute' where id = call_id;
  else
    raise exception 'Call unavailable';
  end if;
end $$;

create function tati_private.end_calls_on_unfollow() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.private_calls set state = 'ended', offer = null, answer = null, expires_at = now() + interval '1 minute'
    where state in ('ringing', 'answered') and (
      (caller = old.owner and recipient = old.target) or (caller = old.target and recipient = old.owner)
    );
  return old;
end $$;
revoke all on function tati_private.end_calls_on_unfollow() from public, anon, authenticated;
create trigger end_calls_on_unfollow after delete on public.follows
  for each row execute function tati_private.end_calls_on_unfollow();

-- Invalidate any pre-existing invitation that could otherwise become answerable after a later follow.
update public.private_calls c set state = 'ended', offer = null, answer = null, expires_at = now() + interval '1 minute'
where c.state in ('ringing','answered') and c.expires_at > now() and not exists (
  select 1 from public.follows outgoing
  join public.follows incoming on incoming.owner = outgoing.target and incoming.target = outgoing.owner
  where outgoing.owner = c.caller and outgoing.target = c.recipient
);
