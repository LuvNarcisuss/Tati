insert into public.posts (id, kind, title, place, byline, asset, duration, status) values
  ('a8f61201-cace-4ad1-a001-000000000001', 'journal', 'A morning in the bamboo grove', 'Kyoto', 'Daisuke Fujita', 'journal-arashiyama', 0, 'published'),
  ('a8f61201-cace-4ad1-a001-000000000002', 'journal', 'Follow the curve of the dunes', 'Morocco', 'Othmane Ettalbi', 'journal-sahara', 0, 'published'),
  ('a8f61201-cace-4ad1-a001-000000000003', 'journal', 'Catch a hillside tram in Lisbon', 'Lisbon', 'Kaique Rocha', 'journal-lisbon', 0, 'published'),
  ('a8f61201-cace-4ad1-a001-000000000004', 'journal', 'A lakeside pause in the Rockies', 'Banff', 'Nicole Seidl', 'journal-banff', 0, 'published'),
  ('a8f61201-cace-4ad1-a001-000000000005', 'journal', 'Reading the terraces at Moray', 'Moray', 'Mike van Schoonderwalt', 'journal-moray', 0, 'published'),
  ('a8f61201-cace-4ad1-a001-000000000006', 'journal', 'Blue domes above the sea', 'Santorini', 'Atypeek Dgn', 'journal-santorini', 0, 'published'),
  ('a8f61201-cace-4ad1-a001-000000000007', 'journal', 'Look up at the gates of Park Guell', 'Barcelona', 'Manuel Torres Garcia', 'journal-barcelona', 0, 'published'),
  ('a8f61201-cace-4ad1-a002-000000000001', 'clip', 'The railway beneath the Matterhorn', 'Swiss Alps', 'SwissHumanity Stories', 'clip-swiss-alpine-train', 12, 'published'),
  ('a8f61201-cace-4ad1-a002-000000000002', 'clip', 'Over an Icelandic cascade', 'Iceland', 'Gylfi Gylfason', 'clip-iceland-waterfall', 12.01, 'published'),
  ('a8f61201-cace-4ad1-a002-000000000003', 'clip', 'A quiet Venetian waterway', 'Venice', 'Mixkit', 'clip-venice-canal', 7.33, 'published'),
  ('a8f61201-cace-4ad1-a002-000000000004', 'clip', 'Past the arches of the Colosseum', 'Rome', 'Max Avans', 'clip-rome-colosseum', 7.2, 'published')
on conflict (id) do nothing;
