create table public.conversation_preferences (
  owner uuid not null references public.travelers(id) on delete cascade,
  peer uuid not null references public.travelers(id) on delete cascade,
  pinned boolean not null default false,
  marked_unread boolean not null default false,
  cleared_at timestamptz,
  cleared_id uuid,
  primary key (owner, peer),
  check (owner <> peer),
  check ((cleared_at is null) = (cleared_id is null))
);
create index conversation_preferences_peer on public.conversation_preferences(peer);
alter table public.conversation_preferences enable row level security;
revoke all on public.conversation_preferences from public, anon, authenticated;
grant select, insert(owner, peer), update(pinned, marked_unread, cleared_at, cleared_id)
  on public.conversation_preferences to authenticated;
create policy own_conversation_preferences on public.conversation_preferences to authenticated
  using (owner = (select auth.uid())) with check (owner = (select auth.uid()));

-- Apply the signed-in reader's cutoff and the existing message visibility policies.
create view public.inbox_messages with (security_invoker = true) as
  select m.*, coalesce(p.pinned, false) as pinned, coalesce(p.marked_unread, false) as marked_unread
  from public.messages m left join public.conversation_preferences p
    on p.owner = (select auth.uid())
    and p.peer = case when m.owner = (select auth.uid()) then m.recipient else m.owner end
  where p.cleared_at is null or (m.created_at, m.id) > (p.cleared_at, p.cleared_id);
revoke all on public.inbox_messages from public, anon, authenticated;
grant select on public.inbox_messages to authenticated;

create function public.update_inbox_conversation(other_person uuid, action text, through_message uuid)
returns void language plpgsql security invoker set search_path = '' as $$
declare
  member uuid := auth.uid();
  boundary timestamptz;
  prefs public.conversation_preferences%rowtype;
begin
  if member is null or other_person is null or member = other_person or action is null
    or action not in ('pin','unpin','read','unread','delete') then
    raise exception 'Invalid conversation action';
  end if;
  select m.created_at into strict boundary from public.messages m where m.id = through_message
    and ((m.owner = member and m.recipient = other_person) or (m.owner = other_person and m.recipient = member));
  insert into public.conversation_preferences(owner, peer) values (member, other_person)
    on conflict (owner, peer) do nothing;
  select * into strict prefs from public.conversation_preferences
    where owner = member and peer = other_person for update;
  if (boundary, through_message) <= (prefs.cleared_at, prefs.cleared_id) then return; end if;

  if action = 'delete' then
    update public.conversation_preferences set cleared_at = boundary, cleared_id = through_message,
      pinned = false, marked_unread = false where owner = member and peer = other_person;
  elsif action in ('pin','unpin') then
    update public.conversation_preferences set pinned = (action = 'pin')
      where owner = member and peer = other_person and pinned <> (action = 'pin');
  else
    update public.conversation_preferences set marked_unread = (action = 'unread')
      where owner = member and peer = other_person and marked_unread <> (action = 'unread');
    if action = 'read' then
      update public.messages m set read_at = now()
        where m.owner = other_person and m.recipient = member and m.read_at is null
          and (m.created_at, m.id) <= (boundary, through_message)
          and (prefs.cleared_at is null or (m.created_at, m.id) > (prefs.cleared_at, prefs.cleared_id));
    end if;
  end if;
end $$;
revoke all on function public.update_inbox_conversation(uuid,text,uuid) from public, anon, authenticated;
grant execute on function public.update_inbox_conversation(uuid,text,uuid) to authenticated;
alter publication supabase_realtime add table public.conversation_preferences;
