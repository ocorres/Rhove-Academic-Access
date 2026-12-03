-- Trail search, details, swipe feed, activity log and recommendations (FR005-FR011; TC-F2, TC-F3).
-- Uses the four class test trails (Table 3) as synthetic rows. Runs in a rolled-back transaction.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(25);
-- Run independently of supabase/seed.sql: remove the local seed rows inside this rolled-back transaction.
delete from auth.users where email like '%@rovetest.com';
delete from public.trail_media where object_path like 'app-bundle/%';
delete from public.trails where id in ('alum', 'mission', 'rancho', 'peaks');

insert into auth.users (id, email, raw_user_meta_data) values
 ('a4000000-0000-4000-8000-000000000001', 'feed-a@example.invalid', '{"username":"feed_hiker"}'),
 ('a4000000-0000-4000-8000-000000000002', 'feed-b@example.invalid', '{"username":"adapt_hiker"}');
insert into public.parks (id, name, area, published) values
 ('t-alum', 'Alum Rock Park', 'San Jose, CA', true), ('t-mission', 'Mission Peak Regional Preserve', 'Fremont, CA', true),
 ('t-rancho', 'Rancho San Antonio Preserve', 'Cupertino, CA', true), ('t-pinnacles', 'Pinnacles National Park', 'Pinnacles, CA', true),
 ('t-synthetic', 'Synthetic Range', 'Nowhere', true);
insert into public.trails (id, park_id, name, city, difficulty, distance_m, ascent_m, dogs_allowed, accessible, rating,
                           latitude, longitude, parking, pet_rules, best_time_to_visit, congestion_level, published) values
 ('t-alum', 't-alum', 'Alum Rock Loop', 'San Jose, CA', 'easy', 4988.97, 128, true, true, 4.6, 37.396, -121.801,
  'Large free lot', 'Dogs allowed', 'Weekday mornings', 'moderate', true),
 ('t-mission', 't-mission', 'Mission Peak Trail', 'Fremont, CA', 'hard', 9977.93, 640, true, false, 4.8, 37.504, -121.880,
  'Small lot, fills by 8:00 AM', 'Dogs on leash', 'Before 8 AM', 'high', true),
 ('t-rancho', 't-rancho', 'Rancho San Antonio Loop', 'Cupertino, CA', 'moderate', 7242.05, 198, false, false, 4.7, 37.332, -122.087,
  'Large free lot', 'No dogs', 'Weekday afternoons', 'moderate', true),
 ('t-peaks', 't-pinnacles', 'High Peaks Trail', 'Pinnacles National Park, CA', 'hard', 8529.52, 404, false, false, 4.9, 36.483, -121.180,
  'Paid lot at visitor center', 'No dogs', 'Spring mornings', 'low', true),
 ('t-hidden', 't-alum', 'Unpublished San Jose Trail', 'San Jose, CA', 'easy', 3000, 50, true, true, 4.0, 37.39, -121.80,
  null, null, null, null, false);
-- 30 synthetic trails for the adaptation test (10 per difficulty, identical except difficulty).
insert into public.trails (id, park_id, name, city, difficulty, distance_m, dogs_allowed, accessible, rating, published)
select 'syn-' || d || '-' || n, 't-synthetic', 'Synthetic ' || d || ' ' || n, 'Nowhere', d, 5000, true, false, 4.0, true
from unnest(array['easy', 'moderate', 'hard']) d, generate_series(1, 10) n;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"a4000000-0000-4000-8000-000000000001","role":"authenticated"}', true);

select is((select trail_id from public.search_trails('Mission Peak Trail') limit 1), 't-mission', 'TC-F2-01 exact name is the first result');
select is((select array_agg(trail_id) from public.search_trails('San Jose')), array['t-alum'], 'TC-F2-02 city search lists only published San Jose trails');
select is((select array_agg(trail_id) from public.search_trails(p_query => 'loop', p_difficulty => 'Easy', p_dogs_allowed => true)),
  array['t-alum'], 'TC-F2-03 Easy + pet-friendly leaves only Alum Rock Loop');
select is((select pet_rules || ' | ' || parking || ' | ' || best_time_to_visit || ' | ' || congestion_level
           from public.trails where id = 't-alum'),
  'Dogs allowed | Large free lot | Weekday mornings | moderate', 'TC-F2-04 trail details include pets, parking, best time and congestion');
select is((select count(*)::integer from public.search_trails('zzqxtrail')), 0, 'TC-F2-05 no matches returns an empty list');
select is((select trail_id from public.search_trails('  mIsSiOn   pEaK  ') limit 1), 't-mission', 'TC-F2-07 case and extra spaces are ignored');
select lives_ok($q$select * from public.search_trails(repeat('a', 300))$q$, 'TC-F2-08 a 300-character search does not fail');
select is((select count(*)::integer from public.search_trails(repeat('a', 300))), 0, 'TC-F2-08 and finds nothing');
select is((select count(*)::integer from public.search_trails('%$#@!&*()')), 0, 'TC-F2-09 special characters are matched literally');
select is((select count(*)::integer from public.search_trails('%')), 0, 'A lone % is not a wildcard');
select is((select array_agg(trail_id) from public.search_trails(p_near_latitude => 37.35, p_near_longitude => -121.85, p_radius_m => 10000)),
  array['t-alum'], 'FR006 location filter uses distance from a point');
select is((select array_agg(trail_id order by trail_id) from public.search_trails(p_min_rating => 4.75)
           where trail_id like 't-%'), array['t-mission', 't-peaks'], 'FR006 rating filter');

-- Swipe feed.
select lives_ok($q$insert into public.trail_swipes (user_id, trail_id, direction)
  values ('a4000000-0000-4000-8000-000000000001', 't-alum', 'like')$q$, 'TC-F3-01 swipe right likes a trail');
select lives_ok($q$insert into public.trail_swipes (user_id, trail_id, direction)
  values ('a4000000-0000-4000-8000-000000000001', 't-peaks', 'dismiss')$q$, 'TC-F3-02 swipe left dismisses a trail');
select is((select array_agg(trail_id) from public.trail_swipes where direction = 'like'), array['t-alum'],
  'TC-F3-01/02 Liked Trails holds only the liked trail');
select is((select array_agg(action order by occurred_at, action) from public.user_interactions), array['like', 'pass'],
  'FR008 likes and dismissals are recorded as activity');
select lives_ok($q$insert into public.trail_swipes (user_id, trail_id, direction)
  values ('a4000000-0000-4000-8000-000000000001', 't-alum', 'like')
  on conflict (user_id, trail_id) do update set direction = excluded.direction$q$, 'TC-F3-06 replaying an offline swipe is safe');
select is((select count(*)::integer from public.trail_swipes where trail_id = 't-alum'), 1, 'TC-F3-06 the replay does not duplicate the like');
select ok(not exists (select 1 from public.recommended_trails(100) where trail_id in ('t-alum', 't-peaks')),
  'Swiped trails leave the feed');
select lives_ok($q$delete from public.trail_swipes where trail_id = 't-peaks'$q$, 'TC-F3-04 undo removes the last swipe');
select ok(exists (select 1 from public.recommended_trails(100) where trail_id = 't-peaks'), 'TC-F3-04 the undone card returns to the feed');
select throws_ok($q$insert into public.trail_swipes (user_id, trail_id, direction)
  values ('a4000000-0000-4000-8000-000000000001', 't-hidden', 'like')$q$, '42501', null, 'Unpublished trails cannot be swiped');

-- TC-F3-07: after every card is swiped the feed is empty.
insert into public.trail_swipes (user_id, trail_id, direction)
select 'a4000000-0000-4000-8000-000000000001', r.trail_id, 'dismiss' from public.recommended_trails(100) r;
select is((select count(*)::integer from public.recommended_trails(100)), 0, 'TC-F3-07 no cards remain after swiping all trails');

-- TC-F3-03: a hiker who prefers Hard but likes 5 Easy and dismisses 5 Hard trails sees mostly Easy/Moderate next.
select set_config('request.jwt.claims', '{"sub":"a4000000-0000-4000-8000-000000000002","role":"authenticated"}', true);
update public.user_preferences set difficulty = 'hard' where user_id = 'a4000000-0000-4000-8000-000000000002';
insert into public.trail_swipes (user_id, trail_id, direction)
select 'a4000000-0000-4000-8000-000000000002'::uuid, 'syn-easy-' || n, 'like' from generate_series(1, 5) n
union all
select 'a4000000-0000-4000-8000-000000000002'::uuid, 'syn-hard-' || n, 'dismiss' from generate_series(1, 5) n;
select cmp_ok((select count(*)::integer from (select difficulty from public.recommended_trails(10)) r
               where difficulty in ('easy', 'moderate')), '>=', 7, 'TC-F3-03 at least 7 of the next 10 cards are Easy or Moderate');
select ok((select bool_and(match_score between 0 and 100) from public.recommended_trails(50)), 'FR009 match scores stay within 0-100');

reset role;
select * from finish();
rollback;
