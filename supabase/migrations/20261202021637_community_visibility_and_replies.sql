-- Keep historical replies valid when a parent is removed. Older comments remain root rows.
alter table public.comments add column parent_id uuid references public.comments(id) on delete set null;
create index comments_parent on public.comments(parent_id) where parent_id is not null;
grant insert(parent_id) on public.comments to authenticated;

create function tati_private.check_reply_parent() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if new.parent_id is not null and not exists (
    select 1 from public.comments c where c.id = new.parent_id and c.post = new.post
  ) then raise exception 'The original comment is unavailable.'; end if;
  return new;
end $$;
create trigger check_reply_parent before insert on public.comments
for each row execute function tati_private.check_reply_parent();

alter table public.reports add column label text not null default 'Reported content',
  add column withdrawn_at timestamptz;
update public.reports r set label = coalesce(case r.kind
  when 'post' then (select title from public.posts where id = r.subject)
  when 'comment' then (select left(body,160) from public.comments where id = r.subject)
  when 'traveler' then (select name from public.travelers where id = r.subject)
end, 'Reported content');
create index active_report_targets on public.reports(owner,kind,subject) where withdrawn_at is null;
grant select on public.reports to authenticated;
create policy read_my_reports on public.reports for select to authenticated using(owner = (select auth.uid()));

create function tati_private.is_reported(target_kind text, target_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.reports where owner = (select auth.uid())
    and kind = target_kind and subject = target_id and withdrawn_at is null)
$$;
revoke all on function tati_private.is_reported(text,uuid) from public;
grant execute on function tati_private.is_reported(text,uuid) to authenticated,anon;
create or replace function tati_private.can_see(person uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not exists(select 1 from public.blocks b where
    (b.owner=auth.uid() and b.target=person) or (b.owner=person and b.target=auth.uid()))
    and not tati_private.is_reported('traveler',person)
$$;
create policy hide_reported_posts on public.posts as restrictive for select
using (not tati_private.is_reported('post',id));
create policy hide_reported_comments on public.comments as restrictive for select
using (not tati_private.is_reported('comment',id));

create function tati_private.describe_report() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare author uuid;
begin
  if new.owner <> auth.uid() then raise exception 'Invalid reporter.'; end if;
  case new.kind
    when 'post' then select p.owner,p.title into author,new.label from public.posts p
      where p.id=new.subject and p.status='published';
    when 'comment' then select c.owner,left(c.body,160) into author,new.label
      from public.comments c where c.id=new.subject;
    when 'traveler' then select t.id,t.name into author,new.label from public.travelers t where t.id=new.subject;
    else raise exception 'Invalid report target.';
  end case;
  if not found or author=auth.uid() then raise exception 'This item cannot be reported.'; end if;
  return new;
end $$;
create trigger describe_report before insert on public.reports for each row execute function tati_private.describe_report();

-- Withdraw all active reasons for this target while preserving the private moderation history.
create function tati_private.withdraw_report(target_kind text, target_id uuid) returns void
language sql security definer set search_path = '' as $$
  update public.reports set withdrawn_at = now() where owner=(select auth.uid())
    and kind=target_kind and subject=target_id and withdrawn_at is null
$$;
create function public.withdraw_report(target_kind text,target_id uuid) returns void
language sql security invoker set search_path = '' as $$ select tati_private.withdraw_report(target_kind,target_id) $$;
revoke all on function tati_private.withdraw_report(text,uuid),public.withdraw_report(text,uuid) from public,anon;
grant execute on function tati_private.withdraw_report(text,uuid),public.withdraw_report(text,uuid) to authenticated;

create or replace function tati_private.clip_counts() returns table(post uuid,likes bigint,discussions bigint)
language sql stable security definer set search_path='' as $$
 select p.id,(select count(*) from public.reactions r where r.post=p.id and r.kind='like' and tati_private.can_see(r.owner)),
 (select count(*) from public.comments c where c.post=p.id and tati_private.can_see(c.owner) and not tati_private.is_reported('comment',c.id))
 from public.posts p where p.status='published' and tati_private.can_see(p.owner) and not tati_private.is_reported('post',p.id)
$$;

-- A block list only needs the display identity, even if the ordinary profile is hidden.
create function tati_private.blocked_travelers() returns table(id uuid,name text,avatar text)
language sql stable security definer set search_path = '' as $$
  select t.id,t.name,case when not exists(select 1 from public.blocks reciprocal
    where reciprocal.owner=t.id and reciprocal.target=auth.uid()) then t.avatar end
  from public.blocks b join public.travelers t on t.id=b.target where b.owner=(select auth.uid())
$$;
create function public.blocked_travelers() returns table(id uuid,name text,avatar text)
language sql stable security invoker set search_path = '' as $$ select * from tati_private.blocked_travelers() $$;
revoke all on function tati_private.blocked_travelers(),public.blocked_travelers() from public,anon;
grant execute on function tati_private.blocked_travelers(),public.blocked_travelers() to authenticated;
create policy blocked_list_portraits on storage.objects for select to authenticated using (
  bucket_id='travel-media' and exists(select 1 from tati_private.blocked_travelers() b where b.avatar=storage.objects.name)
);

-- Retire both send entry points while retaining previous receipts, inventory and wallet history.
revoke execute on function public.send_travel_gift(uuid,text,integer,uuid),
  tati_private.send_travel_gift(uuid,text,integer,uuid) from public,anon,authenticated;
