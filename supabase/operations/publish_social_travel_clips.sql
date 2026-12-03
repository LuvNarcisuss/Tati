-- Publish the four licensed clips with the official editors that curate these travel subjects.
-- The iPhone media pack and Docs/Artwork.json use these exact asset names and creator credits.
-- After publication, run publish_editorial_interactions.sql to populate the editorial threads and follows.
begin;
select pg_advisory_xact_lock(hashtextextended('tati.social-travel-v1', 0));

do $publication$
declare
  item record;
  editor_id uuid;
  old_bio text;
begin
  if not exists (
    select 1 from pg_policies where schemaname = 'public' and tablename = 'posts'
      and policyname = 'social_travel_media_pack' and permissive = 'RESTRICTIVE'
  ) then
    raise exception 'Install the social travel media pack compatibility policy before publication.';
  end if;

  for item in
    select * from (values
      ('a8f61203-cace-4ad1-a002-000000000001'::uuid, 'clip-venice-canal', 'social-marina-selfie',
       'One more selfie at the marina', 'Marina', 'Kampus Production', 12),
      ('a8f61203-cace-4ad1-a002-000000000002'::uuid, 'journal-banff', 'social-cliff-walk',
       'A smile on the cliff trail', 'Cliff Trail', 'Kampus Production', 12),
      ('a8f61203-cace-4ad1-a002-000000000003'::uuid, 'manhattan-crossing', 'social-coffee-stroll',
       'A coffee break for two', 'Shopping District', 'Tim Douglas', 10.01),
      ('a8f61203-cace-4ad1-a002-000000000004'::uuid, 'journal-santorini', 'social-coastal-drive',
       'A seaside stop with the top down', 'Seafront', 'Kampus Production', 8.88)
    ) as clips(id, editor_asset, asset, title, place, credit, duration)
  loop
    select t.id, 'Official Tati editorial account. ' ||
      case when original.kind = 'clip' then 'Video' else 'Photography' end ||
      ' by ' || original.byline || '.'
    into strict editor_id, old_bio
    from public.travelers t join public.posts original on original.owner = t.id
      and original.asset = t.editorial_asset
    where t.editorial_asset = item.editor_asset;

    if exists (select 1 from public.posts p where p.asset = item.asset and p.id <> item.id) then
      raise exception 'Duplicate asset for %', item.asset;
    end if;

    insert into public.posts (id, owner, kind, asset, title, place, byline, duration, status)
    values (item.id, editor_id, 'clip', item.asset, item.title, item.place, item.credit,
      item.duration, 'published')
    on conflict (id) do nothing;

    if not exists (
      select 1 from public.posts p where p.id = item.id and p.owner = editor_id
        and p.kind = 'clip' and p.asset = item.asset and p.title = item.title
        and p.place = item.place and p.byline = item.credit and p.duration = item.duration
        and p.status = 'published'
    ) then raise exception 'Existing post differs from the approved publication: %', item.asset;
    end if;

    update public.travelers
      set bio = 'Official Tati editorial account. Each post credits its photographer or filmmaker.'
      where id = editor_id and editorial_asset = item.editor_asset and bio = old_bio;
  end loop;
end
$publication$;
commit;
