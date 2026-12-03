-- Operator-only, one-time publication for the original Tati catalog.
-- The login namespace is reserved for Tati. No address belongs to a credited creator.
begin;
select pg_advisory_xact_lock(hashtextextended('tati.editorial.catalog.v1', 0));

create temporary table editorial_catalog (
  asset text primary key, credit text not null, nickname text unique not null,
  guest_asset text unique not null, question text not null, answer text not null,
  post_id uuid unique, account_id uuid unique
) on commit drop;

insert into editorial_catalog (asset, credit, nickname, guest_asset, question, answer) values
  ('journal-arashiyama', 'Daisuke Fujita', 'Tati Bamboo Paths', 'seine-summer-style',
   'What gives this bamboo path so much depth?', 'The trunks lean toward the narrow strip of light. Follow the edges of the path and they meet in almost the same spot.'),
  ('journal-banff', 'Nicole Seidl', 'Tati Alpine Lakes', 'clip-swiss-alpine-train',
   'Would the lake still feel this big without the trees in front?', 'Cover the foreground with a finger and compare. The firs give your eye a nearby reference before it reaches the far shore.'),
  ('journal-barcelona', 'Manuel Torres Garcia', 'Tati Mosaic Walks', 'clip-rome-colosseum',
   'Which detail would you crop for a second photo here?', 'The white trim around the upper windows. A close crop would show the curves that nearly disappear against the city in the wide shot.'),
  ('journal-lisbon', 'Kaique Rocha', 'Tati Tram Lines', 'manhattan-crossing',
   'Where does your eye go before you notice the tram?', 'Down the rails first. Their bend carries the eye around the corner and back toward the little patch of red.'),
  ('journal-moray', 'Mike van Schoonderwalt', 'Tati Andean Terraces', 'journal-barcelona',
   'Where would you start tracing the terraces in this frame?', 'Start at the small sunlit patch near the center. Each ring takes a wider turn, which makes the change in scale easy to see.'),
  ('journal-sahara', 'Othmane Ettalbi', 'Tati Desert Light', 'journal-moray',
   'What makes the ridge stand out from the dunes behind it?', 'One face catches the warm light while the other falls into shadow. The tiny figures on the crest also give the ridge a scale.'),
  ('journal-santorini', 'Atypeek Dgn', 'Tati Island Lanes', 'clip-venice-canal',
   'Why does the dome stand out even against a blue sea?', 'The white wall outlines its lower edge, and the softer blue behind it gives the darker dome room to stand apart.'),
  ('clip-swiss-alpine-train', 'SwissHumanity Stories', 'Tati Alpine Rail', 'journal-banff',
   'Which gives a better sense of scale here, the train or the tracks?', 'Try pausing with the train in front of the peak. The small carriages make the mountain feel much taller than the tracks alone do.'),
  ('clip-iceland-waterfall', 'Gylfi Gylfason', 'Tati Waterfall Routes', 'journal-arashiyama',
   'Is there a good point to watch while the white water rushes past?', 'Pick a mossy rock at the edge of the cascade. Holding your eye there makes the changing shape of the foam easier to follow.'),
  ('clip-rome-colosseum', 'Max Avans', 'Tati Roman Arches', 'journal-santorini',
   'What changes when you watch the leaves instead of the arches?', 'The leaves give you a foreground. Look back at the repeated arches and you can feel the distance between the two layers.'),
  ('clip-venice-canal', 'Mixkit', 'Tati Canal Corners', 'journal-lisbon',
   'Which part of the canal view feels most enclosed?', 'Look between the two rows of windows. The tall walls leave only a narrow ribbon of sky above the water.'),
  ('bridge-walk', 'Taryn Elliott', 'Tati Bridge Walks', 'clip-iceland-waterfall',
   'What gives this bridge walk a different feel from a skyline shot?', 'The photographer is in the frame. You get to follow someone looking for a picture as well as see the bridge beyond.'),
  ('london-market', 'Stephen Girling', 'Tati London Markets', 'bridge-walk',
   'What does the high viewpoint reveal about the market?', 'You can follow several walking routes at once. Watch how the open strip down the middle separates the small groups.'),
  ('manhattan-crossing', 'Caleb Oquendo', 'Tati City Crossings', 'london-market',
   'What is easiest to follow in such a busy street scene?', 'Choose one bright jacket near the center. Following it for a moment gives the crowd a rhythm that a still frame misses.'),
  ('seine-summer-style', 'Zenia Diamond', 'Tati Seine Walks', 'journal-sahara',
   'Can you frame the river and the tower without losing the foreground?', 'The bridge already does some of that work here. Its diagonal edge brings the foreground and the tower into the same view.');

do $publication$
declare
  item record;
  work public.posts%rowtype;
  address text;
  editor uuid;
  guest uuid;
  root_comment uuid;
  reply_comment uuid;
begin
  for item in select * from editorial_catalog order by asset loop
    -- A changed credit, duplicate work, or conflicting owner aborts the entire import.
    select * into strict work from public.posts p
      where p.asset = item.asset and p.byline = item.credit and p.status = 'published' for update;
    address := item.asset || '@catalog.tati.invalid';
    select u.id into editor from auth.users u
      where u.email = address and u.raw_app_meta_data->>'tati_editorial_asset' = item.asset;
    if editor is null then
      if work.owner is not null or exists (select 1 from auth.users where email = address)
        or exists (select 1 from public.travelers where lower(name) = lower(item.nickname))
      then raise exception 'Account or work conflict for %', item.asset; end if;
      editor := gen_random_uuid();
      insert into auth.users (
        instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
        raw_app_meta_data, raw_user_meta_data, created_at, updated_at, confirmation_token,
        recovery_token, email_change_token_new, email_change_token_current, email_change, reauthentication_token
      ) values (
        '00000000-0000-0000-0000-000000000000', editor, 'authenticated', 'authenticated', address,
        extensions.crypt(encode(extensions.gen_random_bytes(32), 'hex'), extensions.gen_salt('bf', 10)), now(),
        jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'), 'tati_editorial_asset', item.asset),
        '{}'::jsonb, now(), now(), '', '', '', '', '', ''
      );
      insert into auth.identities (provider_id, user_id, provider, identity_data, created_at, updated_at)
        values (editor::text, editor, 'email', jsonb_build_object('sub', editor::text, 'email', address,
          'email_verified', true, 'phone_verified', false), now(), now());
      update public.travelers set name = item.nickname, editorial_asset = item.asset, place = work.place,
        bio = 'Official Tati editorial account. ' ||
          case when work.kind = 'clip' then 'Video' else 'Photography' end || ' by ' || item.credit || '.'
        where id = editor;
      if not found then raise exception 'Missing profile for %', item.asset; end if;
    end if;
    if not exists (select 1 from public.travelers where id = editor and editorial_asset = item.asset)
      or (work.owner is not null and work.owner <> editor)
    then raise exception 'Editorial identity mismatch for %', item.asset; end if;
    update public.posts set owner = editor where id = work.id and owner is null;
    update editorial_catalog set account_id = editor, post_id = work.id where asset = item.asset;
  end loop;

  for item in select * from editorial_catalog order by asset loop
    select account_id into strict guest from editorial_catalog where asset = item.guest_asset;
    if guest = item.account_id then raise exception 'Self endorsement for %', item.asset; end if;
    insert into public.reactions (owner, post, kind) values (guest, item.post_id, 'like')
      on conflict (owner, post, kind) do nothing;
    root_comment := md5('tati-editorial-question-v1:' || item.post_id::text)::uuid;
    reply_comment := md5('tati-editorial-answer-v1:' || item.post_id::text)::uuid;
    insert into public.comments (id, owner, post, body)
      values (root_comment, guest, item.post_id, item.question) on conflict (id) do nothing;
    insert into public.comments (id, owner, post, parent_id, body)
      values (reply_comment, item.account_id, item.post_id, root_comment, item.answer) on conflict (id) do nothing;
  end loop;
end
$publication$;
commit;
