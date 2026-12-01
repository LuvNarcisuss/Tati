create table public.challenges (
 id uuid primary key default gen_random_uuid(),title text not null, brief text not null,
 starts_at timestamptz not null, closes_at timestamptz not null,cover_asset text,
 check(closes_at>starts_at)
);
alter table public.challenges enable row level security;
revoke all on public.challenges from anon,authenticated;
grant select on public.challenges to anon,authenticated;
create policy visible_challenges on public.challenges for select using(starts_at<=now());
insert into public.challenges(title,brief,starts_at,closes_at,cover_asset) values
('A Walk by the Water','Share a riverside walk, a harbor or a quiet moment by the sea.',date_trunc('week',now()),date_trunc('week',now())+interval '7 days','seine-summer-style');
alter table public.posts add column challenge_id uuid references public.challenges(id);
update public.posts set challenge_id=(select id from public.challenges limit 1) where challenge;
grant insert(challenge_id) on public.posts to authenticated;
create policy active_challenge on public.posts as restrictive for insert to authenticated with check(
 (not challenge and challenge_id is null) or (challenge and exists(select 1 from public.challenges c where c.id=challenge_id and now()>=c.starts_at and now()<c.closes_at))
);
