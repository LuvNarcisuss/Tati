-- Run after the original and social travel catalog publications.
begin;
select pg_advisory_xact_lock(hashtextextended('tati.editorial.interactions.v1', 0));

create temporary table catalog_editors on commit drop as
select t.id, t.editorial_asset as topic
from public.travelers t
join auth.users u on u.id = t.id and u.raw_app_meta_data->>'tati_editorial_asset' = t.editorial_asset
where t.editorial_asset in (
  'bridge-walk', 'clip-iceland-waterfall', 'clip-rome-colosseum', 'clip-swiss-alpine-train',
  'clip-venice-canal', 'journal-arashiyama', 'journal-banff', 'journal-barcelona',
  'journal-lisbon', 'journal-moray', 'journal-sahara', 'journal-santorini',
  'london-market', 'manhattan-crossing', 'seine-summer-style'
);

-- This interest-weighted draw is fixed so publishing content never reshuffles accounts.
create temporary table selected_follows on commit drop as
select a.id as owner, b.id as target
from (values
    ('bridge-walk', array['clip-iceland-waterfall', 'clip-swiss-alpine-train']),
    ('clip-iceland-waterfall', array['clip-venice-canal', 'journal-banff', 'seine-summer-style']),
    ('clip-rome-colosseum', array['clip-iceland-waterfall', 'clip-venice-canal']),
    ('clip-swiss-alpine-train', array['journal-lisbon', 'journal-sahara', 'seine-summer-style']),
    ('clip-venice-canal', array['clip-iceland-waterfall', 'journal-lisbon', 'journal-sahara', 'journal-santorini', 'seine-summer-style']),
    ('journal-arashiyama', array['journal-moray', 'seine-summer-style']),
    ('journal-banff', array['clip-iceland-waterfall', 'journal-arashiyama', 'journal-moray']),
    ('journal-barcelona', array['clip-venice-canal', 'journal-lisbon', 'london-market']),
    ('journal-lisbon', array['bridge-walk', 'clip-swiss-alpine-train', 'clip-venice-canal', 'journal-barcelona', 'london-market']),
    ('journal-moray', array['clip-iceland-waterfall', 'clip-rome-colosseum', 'clip-swiss-alpine-train', 'journal-sahara']),
    ('journal-sahara', array['clip-iceland-waterfall', 'clip-venice-canal', 'journal-arashiyama', 'journal-banff', 'journal-santorini', 'manhattan-crossing']),
    ('journal-santorini', array['clip-rome-colosseum', 'journal-barcelona', 'london-market', 'manhattan-crossing']),
    ('london-market', array['journal-arashiyama', 'manhattan-crossing', 'seine-summer-style']),
    ('manhattan-crossing', array['bridge-walk', 'clip-venice-canal', 'journal-moray', 'london-market']),
    ('seine-summer-style', array['manhattan-crossing'])
) as pick(topic, targets)
join catalog_editors a on a.topic = pick.topic
cross join lateral unnest(pick.targets) as choice(topic)
join catalog_editors b on b.topic = choice.topic;

do $follows$
declare
  edge_count integer;
begin
  if (select count(*) from catalog_editors) <> 15
    or (select count(distinct (owner, target)) from selected_follows where owner <> target) <> 50 then
    raise exception 'The original editorial roster and its 50 distinct follow selections are required.';
  end if;
  select count(*) into edge_count from public.follows f
    join catalog_editors a on a.id = f.owner join catalog_editors b on b.id = f.target;

  if edge_count = 210 then
    -- Convert the previous complete graph only. A later publication preserves individual edits.
    delete from public.follows f using catalog_editors a, catalog_editors b
    where f.owner = a.id and f.target = b.id
      and not exists (select 1 from selected_follows s where s.owner = f.owner and s.target = f.target);
  elsif edge_count = 0 then
    insert into public.follows(owner, target)
    select s.owner, s.target from selected_follows s
    where not exists (
      select 1 from public.blocks b where (b.owner = s.owner and b.target = s.target)
        or (b.owner = s.target and b.target = s.owner)
    )
    on conflict (owner, target) do nothing;
  end if;
end
$follows$;

do $publication$
declare
  entry record;
  work public.posts%rowtype;
  host uuid;
  guest uuid;
  question_id uuid;
begin
  for entry in select * from (values
    ('social-marina-selfie', 'clip-venice-canal', 'bridge-walk',
     'Which moment would you pick for the group photo?', 'The moment the phone drops a little. You can see all three smiles and still make out the boats behind them.'),
    ('social-cliff-walk', 'journal-banff', 'clip-swiss-alpine-train',
     'What gives this portrait a sense of the trail?', 'The curve of the ridge behind her shoulder. Leave a little room for it when you frame the shot.'),
    ('social-coffee-stroll', 'manhattan-crossing', 'london-market',
     'What detail makes this feel like an afternoon out together?', 'They keep their coffee cups in the shot as they lean toward the phone. Even the quick photo feels like part of their coffee break.'),
    ('social-coastal-drive', 'journal-santorini', 'seine-summer-style',
     'What would you keep in a tighter crop of this stop?', 'The red sleeve, the edge of the convertible and a strip of sea. Together they tell you who stopped here and why.')
  ) as threads(asset, host_topic, guest_topic, question, reply) loop
    select id into strict host from catalog_editors where topic = entry.host_topic;
    select id into strict guest from catalog_editors where topic = entry.guest_topic;
    select p.* into strict work from public.posts p
      where p.asset = entry.asset and p.owner = host and p.kind = 'clip' and p.status = 'published';
    if exists (select 1 from public.blocks where (owner = guest and target = host)
      or (owner = host and target = guest)) then continue; end if;

    insert into public.reactions(owner, post, kind) values (guest, work.id, 'like')
      on conflict (owner, post, kind) do nothing;
    question_id := md5('tati-editorial-question-v1:' || work.id::text)::uuid;
    insert into public.comments(id, owner, post, body) values (question_id, guest, work.id, entry.question)
      on conflict (id) do nothing;
    insert into public.comments(id, owner, post, parent_id, body)
      values (md5('tati-editorial-answer-v1:' || work.id::text)::uuid, host, work.id, question_id, entry.reply)
      on conflict (id) do nothing;
  end loop;

  -- A second topic desk selects each feature for its connection to that desk's subject.
  for entry in select * from (values
    ('bridge-walk', 'seine-summer-style'), ('clip-iceland-waterfall', 'journal-banff'),
    ('clip-rome-colosseum', 'journal-barcelona'), ('clip-swiss-alpine-train', 'journal-lisbon'),
    ('clip-venice-canal', 'bridge-walk'), ('journal-arashiyama', 'journal-banff'),
    ('journal-banff', 'clip-iceland-waterfall'), ('journal-barcelona', 'journal-lisbon'),
    ('journal-lisbon', 'london-market'), ('journal-moray', 'journal-sahara'),
    ('journal-sahara', 'journal-santorini'), ('journal-santorini', 'seine-summer-style'),
    ('london-market', 'manhattan-crossing'), ('manhattan-crossing', 'journal-lisbon'),
    ('seine-summer-style', 'bridge-walk'), ('social-marina-selfie', 'journal-santorini'),
    ('social-cliff-walk', 'clip-iceland-waterfall'), ('social-coffee-stroll', 'journal-barcelona'),
    ('social-coastal-drive', 'clip-venice-canal')
  ) as selections(asset, guest_topic) loop
    select id into strict guest from catalog_editors where topic = entry.guest_topic;
    select p.* into strict work from public.posts p join catalog_editors e on e.id = p.owner
      where p.asset = entry.asset and p.status = 'published';
    if guest <> work.owner and not exists (select 1 from public.blocks b where
      (b.owner = guest and b.target = work.owner) or (b.owner = work.owner and b.target = guest)) then
      insert into public.reactions(owner, post, kind) values (guest, work.id, 'like')
        on conflict (owner, post, kind) do nothing;
    end if;
  end loop;
end
$publication$;
commit;
