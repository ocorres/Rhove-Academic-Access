-- Save, rate and review trails (FR011-FR013; TC-F4). Runs in a rolled-back transaction.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(18);
-- Run independently of supabase/seed.sql: remove the local seed rows inside this rolled-back transaction.
delete from auth.users where email like '%@rovetest.com';
delete from public.trail_media where object_path like 'app-bundle/%';
delete from public.trails where id in ('alum', 'mission', 'rancho', 'peaks');

insert into auth.users (id, email, raw_user_meta_data) values
 ('a5000000-0000-4000-8000-000000000001', 'review-a@example.invalid', '{"username":"hiker_a"}'),
 ('a5000000-0000-4000-8000-000000000002', 'review-b@example.invalid', '{"username":"hiker_b"}');
insert into public.parks (id, name, area, published) values ('r-park', 'Synthetic park', 'Test', true);
insert into public.trails (id, park_id, name, city, difficulty, rating, published) values
 ('r-alum', 'r-park', 'Alum Rock Loop', 'San Jose, CA', 'easy', 4.6, true),
 ('r-mission', 'r-park', 'Mission Peak Trail', 'Fremont, CA', 'hard', 4.8, true),
 ('r-rancho', 'r-park', 'Rancho San Antonio Loop', 'Cupertino, CA', 'moderate', 4.7, true),
 ('r-peaks', 'r-park', 'High Peaks Trail', 'Pinnacles National Park, CA', 'hard', 4.9, true);

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"a5000000-0000-4000-8000-000000000001","role":"authenticated"}', true);

-- TC-F4-01/02: save and unsave (Saved Trails = interested_trails), recorded as activity (FR008/FR011).
select lives_ok($q$insert into public.interested_trails (user_id, trail_id) values ('a5000000-0000-4000-8000-000000000001', 'r-mission')$q$,
  'TC-F4-01 save Mission Peak Trail');
select is((select array_agg(trail_id) from public.interested_trails), array['r-mission'], 'TC-F4-01 it appears in Saved Trails');
select lives_ok($q$delete from public.interested_trails where trail_id = 'r-mission'$q$, 'TC-F4-02 unsave it');
select is((select array_agg(action order by action) from public.user_interactions where trail_id = 'r-mission'),
  array['save', 'unsave'], 'FR008 save and unsave are recorded');

-- TC-F4-03/04: rate, review and edit.
select lives_ok($q$insert into public.trail_reviews (user_id, trail_id, rating, body)
  values ('a5000000-0000-4000-8000-000000000001', 'r-alum', 4, 'Great views and easy parking. Busy after 10 AM.')$q$,
  'TC-F4-03 post a 4-star review');
select is((select username || ' ' || rating || ' ' || body from public.trail_review_feed where trail_id = 'r-alum' limit 1),
  'hiker_a 4 Great views and easy parking. Busy after 10 AM.', 'TC-F4-03 the review shows the username, stars and text');
select is((select average_rating::text || '/' || review_count from public.trails where id = 'r-alum'), '4.00/1',
  'FR012 the trail average is recalculated');
select lives_ok($q$update public.trail_reviews set rating = 5, body = 'Great views and easy parking.'
  where user_id = 'a5000000-0000-4000-8000-000000000001' and trail_id = 'r-alum'$q$, 'TC-F4-04 edit your own review');
select ok((select is_edited and rating = 5 from public.trail_review_feed where trail_id = 'r-alum'), 'TC-F4-04 the review is marked Edited');
select is((select average_rating from public.trails where id = 'r-alum'), 5.00::numeric(3, 2), 'FR012 the average follows the edit');

select throws_ok($q$insert into public.trail_reviews (user_id, trail_id, body)
  values ('a5000000-0000-4000-8000-000000000001', 'r-rancho', 'Nice shade.')$q$, '23502', null, 'TC-F4-05 a review needs a star rating');
select throws_ok($q$insert into public.trail_reviews (user_id, trail_id, rating)
  values ('a5000000-0000-4000-8000-000000000001', 'r-rancho', 6)$q$, '23514', null, 'Ratings are 1 to 5 stars');
select lives_ok($q$insert into public.trail_reviews (user_id, trail_id, rating, body)
  values ('a5000000-0000-4000-8000-000000000001', 'r-rancho', 3, repeat('a', 500))$q$, 'TC-F4-06 a 500-character review posts');
select lives_ok($q$insert into public.trail_reviews (user_id, trail_id, rating, body)
  values ('a5000000-0000-4000-8000-000000000001', 'r-mission', 2, '<script>alert(''hi'')</script>')$q$, 'TC-F4-07 script text is accepted as data');
select is((select body from public.trail_reviews where trail_id = 'r-mission'), '<script>alert(''hi'')</script>',
  'TC-F4-07 and stored as plain text, unchanged');
select throws_ok($q$insert into public.trail_reviews (user_id, trail_id, rating, body)
  values ('a5000000-0000-4000-8000-000000000001', 'r-alum', 4, 'Steep but worth it.')$q$, '23505', null,
  'TC-F4-08 a second quick Post of the same review is rejected');

select set_config('request.jwt.claims', '{"sub":"a5000000-0000-4000-8000-000000000002","role":"authenticated"}', true);
select throws_ok($q$insert into public.trail_reviews (user_id, trail_id, rating, body)
  values ('a5000000-0000-4000-8000-000000000002', 'r-rancho', 3, repeat('a', 501))$q$, '23514', null, 'TC-F4-06 a 501-character review is rejected');
with changed as (update public.trail_reviews set rating = 1 where user_id = 'a5000000-0000-4000-8000-000000000001' returning id)
select is((select count(*)::integer from changed), 0, 'Hikers cannot edit someone else''s review');

reset role;
select * from finish();
rollback;
