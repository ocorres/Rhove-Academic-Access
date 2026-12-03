-- Rhove functional release: Test Setup catalog (Test Cases document, Table 3) for every environment.
-- The four test trails with their parks, and the 12 feed posts as trail_media rows (bundled app media,
-- credits from MEDIA_CREDITS.md). Contains no accounts or personal data. Idempotent.
begin;

-- ---------------------------------------------------------------------------
-- Table 3: test trails. Ids match the app's DemoData. Coordinates are approximate park locations,
-- not verified trailheads; ratings are sample values until real reviews exist.
-- ---------------------------------------------------------------------------
insert into public.parks (id, name, area, timezone, published) values
  ('alum-rock-park', 'Alum Rock Park', 'San Jose, CA', 'America/Los_Angeles', true),
  ('mission-peak-preserve', 'Mission Peak Regional Preserve', 'Fremont, CA', 'America/Los_Angeles', true),
  ('rancho-san-antonio', 'Rancho San Antonio Preserve', 'Cupertino, CA', 'America/Los_Angeles', true),
  ('pinnacles', 'Pinnacles National Park', 'Pinnacles National Park, CA', 'America/Los_Angeles', true)
on conflict (id) do nothing;

insert into public.trails (id, park_id, name, city, difficulty, distance_m, ascent_m, dogs_allowed, accessible, rating,
                           summary, parking, pet_rules, best_time_to_visit, congestion_level, tags, latitude, longitude, published) values
  ('alum', 'alum-rock-park', 'Alum Rock Loop', 'San Jose, CA', 'easy', 4988.97, 128, true, true, 4.6,
   'An easy-going introduction to getting outdoors. Explore shade, open views, and a little room to slow down.',
   'Large free lot', 'Dogs allowed', 'Weekday mornings', 'moderate',
   '{Scenery,"Social connection",Spirituality}', 37.396, -121.801, true),
  ('mission', 'mission-peak-preserve', 'Mission Peak Trail', 'Fremont, CA', 'hard', 9977.93, 640, true, false, 4.8,
   'A summit-focused outing for hikers looking for a challenge and expansive views. Leave time to enjoy the climb.',
   'Small lot, fills by 8:00 AM', 'Dogs on leash', 'Before 8 AM on weekdays', 'high',
   '{Health,"Photos & videos",Exploration}', 37.504, -121.880, true),
  ('rancho', 'rancho-san-antonio', 'Rancho San Antonio Loop', 'Cupertino, CA', 'moderate', 7242.05, 198, false, false, 4.7,
   'Find your pace on a longer nature outing. A chance to recharge, explore, and share time outside.',
   'Large free lot', 'No dogs', 'Weekday afternoons', 'moderate',
   '{Health,Spirituality,"Social connection"}', 37.332, -122.087, true),
  ('peaks', 'pinnacles', 'High Peaks Trail', 'Pinnacles National Park, CA', 'hard', 8529.52, 404, false, false, 4.9,
   'A more demanding adventure with dramatic scenery. Make space for preparation and a full day outdoors.',
   'Paid lot at visitor center', 'No dogs', 'Spring mornings', 'low',
   '{Scenery,Exploration,"Photos & videos"}', 36.483, -121.180, true)
on conflict (id) do nothing;

-- Feed posts as media rows (needed before likes on posts can sync). Bundled app assets; see MEDIA_CREDITS.md.
insert into public.trail_media (id, trail_id, kind, object_path, caption, credit, license, published)
select v.id, v.trail_id, v.kind, 'app-bundle/' || v.file, v.caption,
       case when v.kind = 'video' then 'Mathanprasath K / Wikimedia Commons' else 'Unsplash (source in MEDIA_CREDITS.md)' end,
       case when v.kind = 'video' then 'CC BY 4.0' else 'Unsplash License' end, true
from (values
  ('alum-1', 'alum', 'photo', 'forest.jpg', 'Start with a trail that fits your pace.'),
  ('mission-1', 'mission', 'photo', 'ridge.jpg', 'Explore the trail, then decide if the climb is for you.'),
  ('rancho-1', 'rancho', 'video', 'forest-walk.mp4', 'Forest inspiration for a slower kind of afternoon.'),
  ('peaks-1', 'peaks', 'photo', 'summit.jpg', 'A new perspective starts with a little preparation.'),
  ('alum-2', 'alum', 'video', 'forest-walk.mp4', 'A second look at the kind of outing you could plan.'),
  ('mission-2', 'mission', 'photo', 'summit.jpg', 'Check distance, elevation, and the plan before you go.'),
  ('rancho-2', 'rancho', 'photo', 'forest.jpg', 'Learn a little more before adding a trail to your plans.'),
  ('peaks-2', 'peaks', 'photo', 'ridge.jpg', 'Interested doesn''t have to mean ready to go today.'),
  ('alum-3', 'alum', 'photo', 'forest.jpg', 'Find the time and the company that work for you.'),
  ('mission-3', 'mission', 'photo', 'ridge.jpg', 'Keep this idea for when you''re ready.'),
  ('rancho-3', 'rancho', 'photo', 'woods.jpg', 'Outdoor inspiration, one trail idea at a time.'),
  ('peaks-3', 'peaks', 'photo', 'summit.jpg', 'Explore the details to see whether this outing fits.')
) as v (id, trail_id, kind, file, caption)
on conflict (id) do nothing;

commit;
