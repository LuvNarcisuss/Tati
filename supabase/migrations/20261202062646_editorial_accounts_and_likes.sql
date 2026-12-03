-- Only the project operator can assign a bundled portrait and editorial status.
alter table public.travelers add column editorial_asset text
  check (editorial_asset ~ '^[a-z0-9][a-z0-9-]{0,79}$');
create unique index travelers_editorial_asset on public.travelers(editorial_asset)
  where editorial_asset is not null;

-- Public editorial endorsements follow the existing visibility of both the work and its editor.
create policy visible_editorial_likes on public.reactions for select to authenticated using (
  kind = 'like'
  and exists (select 1 from public.travelers t where t.id = reactions.owner and t.editorial_asset is not null)
  and exists (select 1 from public.posts p where p.id = reactions.post and p.status = 'published')
);

create function public.work_counts()
returns table(post uuid, likes bigint, discussions bigint, editorial_likes bigint)
language sql stable security invoker set search_path = '' as $$
  select c.post, c.likes, c.discussions, coalesce(e.total, 0)
  from public.clip_counts() c
  left join (
    select r.post, count(*) as total from public.reactions r
    join public.travelers t on t.id = r.owner
    where r.kind = 'like' and t.editorial_asset is not null
    group by r.post
  ) e on e.post = c.post
$$;
revoke all on function public.work_counts() from public, anon;
grant execute on function public.work_counts() to authenticated;
