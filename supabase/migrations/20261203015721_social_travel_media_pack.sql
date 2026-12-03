-- Older apps cannot render the bundled portraits and movies used by these four clips.
-- A media-pack declaration only narrows the rows allowed by the existing visibility policies.
create policy social_travel_media_pack on public.posts
as restrictive for select to anon, authenticated
using (
  id not in (
    'a8f61203-cace-4ad1-a002-000000000001',
    'a8f61203-cace-4ad1-a002-000000000002',
    'a8f61203-cace-4ad1-a002-000000000003',
    'a8f61203-cace-4ad1-a002-000000000004'
  ) or (select 'social-travel-v1' = any(regexp_split_to_array(
    coalesce(nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-tati-media-packs', ''),
    '[[:space:]]*,[[:space:]]*'
  )))
);
