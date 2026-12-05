-- Optional: 20 invented trails so the swipe tests (TC-F3-03, TC-F3-05, TC-F3-07) have enough cards.
-- They are not real places. Not a migration: run it by hand in a test database, and safe to run again.
-- None are near San Jose or allow dogs, so the search tests (TC-F2-02, TC-F2-03) still give the expected results.
-- To hide them later:  update public.trails set published = false where id like 'sample-%';
begin;

insert into public.parks (id, name, area, timezone, published) values
  ('sample-park', 'Sample Park (not a real place)', 'Sampleville, CA', 'America/Los_Angeles', true)
on conflict (id) do nothing;

insert into public.trails (id, park_id, name, city, difficulty, distance_m, ascent_m, dogs_allowed, accessible, rating,
                           summary, parking, best_time_to_visit, congestion_level, tags, published)
select 'sample-' || d.difficulty || '-' || n, 'sample-park', 'Sample ' || initcap(d.difficulty) || ' Trail ' || n,
       'Sampleville, CA', d.difficulty, d.meters + n * 200, d.ascent + n * 10, false, d.difficulty = 'easy', 4.0,
       'An invented trail for testing the swipe feed.', 'Sample parking', 'Mornings', 'low', '{Scenery}', true
from (values ('easy', 2000, 30, 8), ('moderate', 5000, 200, 6), ('hard', 9000, 600, 6)) as d (difficulty, meters, ascent, how_many)
cross join lateral generate_series(1, d.how_many) as n
on conflict (id) do update set published = true;

commit;
