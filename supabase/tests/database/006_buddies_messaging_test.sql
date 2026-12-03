-- Roving Buddy matching/requests and messaging (FR017-FR022; TC-F6, TC-F7). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(32);
-- Run independently of supabase/seed.sql: remove the local seed rows inside this rolled-back transaction.
delete from auth.users where email like '%@rovetest.com';
delete from public.trail_media where object_path like 'app-bundle/%';
delete from public.trails where id in ('alum', 'mission', 'rancho', 'peaks');

insert into auth.users (id, email, raw_user_meta_data) values
 ('a6000000-0000-4000-8000-00000000000a', 'buddy-a@example.invalid', '{"username":"hiker_a"}'),
 ('a6000000-0000-4000-8000-00000000000b', 'buddy-b@example.invalid', '{"username":"hiker_b"}'),
 ('a6000000-0000-4000-8000-00000000000c', 'buddy-c@example.invalid', '{"username":"private_hiker"}'),
 ('a6000000-0000-4000-8000-00000000000d', 'buddy-d@example.invalid', '{"username":"far_hiker"}'),
 ('a6000000-0000-4000-8000-00000000000e', 'buddy-e@example.invalid', '{"username":"new_hiker"}'),
 ('a6000000-0000-4000-8000-00000000000f', 'buddy-f@example.invalid', '{"username":"no_prefs"}');
insert into public.parks (id, name, area, published) values ('b-park', 'Synthetic park', 'Test', true);
insert into public.trails (id, park_id, name, city, published) values ('b-mission', 'b-park', 'Mission Peak Trail', 'Fremont, CA', true);
-- A and B share preferences (Table 2); D differs and is far away; C is not discoverable.
insert into public.buddy_preferences (user_id, discoverable, preferred_difficulty, typical_distance_m, pace,
                                      pet_preference, availability, latitude, longitude, radius_m) values
 ('a6000000-0000-4000-8000-00000000000a', true, 'moderate', 6437, 'moderate', 'no_preference', '{weekend_morning}', 37.33, -121.89, 16093.44),
 ('a6000000-0000-4000-8000-00000000000b', true, 'moderate', 6437, 'moderate', 'no_preference', '{weekend_morning}', 37.34, -121.88, 16093.44),
 ('a6000000-0000-4000-8000-00000000000c', false, 'moderate', 6437, 'moderate', 'no_preference', '{}', 37.34, -121.88, 16093.44),
 ('a6000000-0000-4000-8000-00000000000d', true, 'hard', 16000, 'fast', 'no_pets', '{}', 38.58, -121.49, 16093.44),
 ('a6000000-0000-4000-8000-00000000000e', true, 'easy', 4000, 'relaxed', 'with_pets', '{}', 37.30, -121.90, 16093.44);
insert into public.interested_trails (user_id, trail_id) values
 ('a6000000-0000-4000-8000-00000000000a', 'b-mission'), ('a6000000-0000-4000-8000-00000000000b', 'b-mission');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);

select is((select username from public.buddy_recommendations(10) limit 1), 'hiker_b', 'TC-F6-01 Hiker B (same preferences) is the top match');
select ok((select shared_interests @> array['Moderate trails', '10 mile radius', 'Both like Mission Peak Trail']
           from public.buddy_recommendations(10) where username = 'hiker_b'), 'FR018 shared interests explain the match');
select cmp_ok((select match_score from public.buddy_recommendations(10) where username = 'hiker_b'), '>',
              (select match_score from public.buddy_recommendations(10) where username = 'far_hiker'), 'FR018 closer preferences score higher');
select ok(not exists (select 1 from public.buddy_recommendations(10) where username = 'private_hiker'), 'Hikers who opt out are never recommended');
select ok((select distance_band = 'Under 5 miles' from public.buddy_recommendations(10) where username = 'hiker_b'),
  'Only a distance band is shown, never the exact location');
select is((select count(*)::integer from public.buddy_preferences), 1, 'Buddy preferences (and location) are private');

select lives_ok($q$insert into public.buddy_requests (sender_id, receiver_id)
  values ('a6000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-00000000000b')$q$, 'TC-F6-02 send a buddy request');
select is((select relationship from public.buddy_recommendations(10) where username = 'hiker_b'), 'request_sent', 'TC-F6-02 the card shows Request Sent');
select throws_ok($q$insert into public.buddy_requests (sender_id, receiver_id)
  values ('a6000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-00000000000b')$q$, '23505', null, 'A second request to the same hiker is rejected');
select throws_ok($q$update public.buddy_requests set status = 'accepted' where receiver_id = 'a6000000-0000-4000-8000-00000000000b'$q$,
  '23514', null, 'The sender cannot accept their own request');
select throws_ok($q$insert into public.buddy_requests (sender_id, receiver_id)
  values ('a6000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-00000000000c')$q$, '23514', null, 'Opted-out hikers cannot be requested');

select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000b","role":"authenticated"}', true);
select lives_ok($q$update public.buddy_requests set status = 'accepted' where sender_id = 'a6000000-0000-4000-8000-00000000000a'$q$,
  'TC-F6-03 Hiker B accepts');
select is((select array_agg(username) from public.my_buddies), array['hiker_a'], 'TC-F6-03 hiker_a is in Hiker B''s buddies');
select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);
select is((select array_agg(username) from public.my_buddies), array['hiker_b'], 'TC-F6-03 hiker_b is in Hiker A''s buddies');
select is((select count(*)::integer from public.conversations), 1, 'FR021 the match starts a conversation');
select throws_ok($q$insert into public.buddy_requests (sender_id, receiver_id)
  values ('a6000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-00000000000b')$q$, '23505', null, 'TC-F6-05 existing buddies cannot be requested again');
select ok(not exists (select 1 from public.buddy_recommendations(10) where username = 'hiker_b'), 'TC-F6-05 buddies leave the recommendations');

-- TC-F6-04: decline.
select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000e","role":"authenticated"}', true);
insert into public.buddy_requests (sender_id, receiver_id) values ('a6000000-0000-4000-8000-00000000000e', 'a6000000-0000-4000-8000-00000000000b');
select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000b","role":"authenticated"}', true);
select lives_ok($q$update public.buddy_requests set status = 'declined' where sender_id = 'a6000000-0000-4000-8000-00000000000e'$q$, 'TC-F6-04 decline');
select is((select array_agg(username) from public.my_buddies), array['hiker_a'], 'TC-F6-04 new_hiker is not added');

-- TC-F6-06: two hikers request each other; only one connection results.
select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);
insert into public.buddy_requests (sender_id, receiver_id) values ('a6000000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-00000000000e');
select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000e","role":"authenticated"}', true);
insert into public.buddy_requests (sender_id, receiver_id) values ('a6000000-0000-4000-8000-00000000000e', 'a6000000-0000-4000-8000-00000000000a');
select is((select string_agg(status, ',') from public.buddy_requests
           where 'a6000000-0000-4000-8000-00000000000a' in (sender_id, receiver_id)
             and 'a6000000-0000-4000-8000-00000000000e' in (sender_id, receiver_id)), 'accepted',
  'TC-F6-06 mutual requests become exactly one accepted connection');

select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000f","role":"authenticated"}', true);
select throws_ok($q$select * from public.buddy_recommendations(10)$q$, '23514', 'Set up your buddy preferences first.',
  'Hikers must set buddy preferences before browsing');

-- Messaging between A and B.
select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);
create temporary table ab on commit drop as
  select id from public.conversations
  where user_low = least('a6000000-0000-4000-8000-00000000000a'::uuid, 'a6000000-0000-4000-8000-00000000000b'::uuid)
    and user_high = greatest('a6000000-0000-4000-8000-00000000000a'::uuid, 'a6000000-0000-4000-8000-00000000000b'::uuid);
grant select on ab to authenticated;
select lives_ok($q$insert into public.messages (conversation_id, sender_id, body, client_message_id)
  select id, 'a6000000-0000-4000-8000-00000000000a', 'Want to hike Mission Peak on Saturday at 8 AM?',
         'c6000000-0000-4000-8000-000000000001' from ab$q$, 'TC-F7-01 send a message to a buddy');
select throws_ok($q$insert into public.messages (conversation_id, sender_id, body) select id, 'a6000000-0000-4000-8000-00000000000a', '' from ab$q$,
  '23514', null, 'TC-F7-03 an empty message is not sent');
select throws_ok($q$insert into public.messages (conversation_id, sender_id, body) select id, 'a6000000-0000-4000-8000-00000000000a', '     ' from ab$q$,
  '23514', null, 'TC-F7-04 a spaces-only message is not sent');
select throws_ok($q$insert into public.messages (conversation_id, sender_id, body) select id, 'a6000000-0000-4000-8000-00000000000a', repeat('b', 1001) from ab$q$,
  '23514', null, 'TC-F7-05 a 1,001-character message is rejected');
select throws_ok($q$insert into public.messages (conversation_id, sender_id, body, client_message_id)
  select id, 'a6000000-0000-4000-8000-00000000000a', 'Want to hike Mission Peak on Saturday at 8 AM?', 'c6000000-0000-4000-8000-000000000001' from ab$q$,
  '23505', null, 'TC-F7-06 retrying an offline message does not send it twice');
select lives_ok($q$insert into public.messages (conversation_id, sender_id, body) select id, 'a6000000-0000-4000-8000-00000000000a', '¡Vamos! 🏔 一起去爬山' from ab$q$,
  'TC-F7-07 emoji and other languages');

select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000b","role":"authenticated"}', true);
select is((select array_agg(body order by created_at, body collate "C") from public.messages),
  array['Want to hike Mission Peak on Saturday at 8 AM?', '¡Vamos! 🏔 一起去爬山'], 'TC-F7-02/07 Hiker B receives both messages exactly as typed');
with r as (update public.messages set read_at = now() returning id)
select is((select count(*)::integer from r), 2, 'The recipient can mark messages as read');

select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000d","role":"authenticated"}', true);
select is((select count(*)::integer from public.messages), 0, 'Non-members cannot read the conversation');
select throws_ok($q$insert into public.messages (conversation_id, sender_id, body) select id, 'a6000000-0000-4000-8000-00000000000d', 'hi' from ab$q$,
  '42501', null, 'Non-members cannot post in the conversation');

-- After removing the buddy, messaging stops.
select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000b","role":"authenticated"}', true);
update public.buddy_requests set status = 'removed' where sender_id = 'a6000000-0000-4000-8000-00000000000a' and status = 'accepted';
select set_config('request.jwt.claims', '{"sub":"a6000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);
select throws_ok($q$insert into public.messages (conversation_id, sender_id, body) select id, 'a6000000-0000-4000-8000-00000000000a', 'Still there?' from ab$q$,
  '42501', null, 'Removed buddies can no longer message each other');

reset role;
select * from finish();
rollback;
