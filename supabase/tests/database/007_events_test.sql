-- Group hiking events (FR023-FR026; TC-F8). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(26);
-- Run independently of supabase/seed.sql: remove the local seed rows inside this rolled-back transaction.
delete from auth.users where email like '%@rovetest.com';
delete from public.trail_media where object_path like 'app-bundle/%';
delete from public.trails where id in ('alum', 'mission', 'rancho', 'peaks');

insert into auth.users (id, email, raw_user_meta_data) values
 ('a7000000-0000-4000-8000-00000000000a', 'event-a@example.invalid', '{"username":"hiker_a"}'),
 ('a7000000-0000-4000-8000-00000000000b', 'event-b@example.invalid', '{"username":"hiker_b"}'),
 ('a7000000-0000-4000-8000-00000000000e', 'event-e@example.invalid', '{"username":"new_hiker"}');
insert into public.parks (id, name, area, published) values ('e-park', 'Synthetic park', 'Test', true);
insert into public.trails (id, park_id, name, city, difficulty, latitude, longitude, published) values
 ('e-mission', 'e-park', 'Mission Peak Trail', 'Fremont, CA', 'hard', 37.504, -121.880, true),
 ('e-alum', 'e-park', 'Alum Rock Loop', 'San Jose, CA', 'easy', 37.396, -121.801, true);

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"a7000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);

select lives_ok($q$insert into public.hiking_events (id, organizer_id, trail_id, name, starts_at, max_participants)
  values ('e7000000-0000-4000-8000-000000000001', 'a7000000-0000-4000-8000-00000000000a', 'e-mission',
          'Saturday Sunrise Hike', now() + interval '11 days', 10)$q$, 'TC-F8-01 create an event');
select is((select organizer_username || ' ' || attending_count || '/' || max_participants || ' ' || difficulty
           from public.event_summaries where id = 'e7000000-0000-4000-8000-000000000001'),
  'hiker_a 1/10 hard', 'TC-F8-01 the organizer is host and first attendee; difficulty comes from the trail');
select throws_ok($q$insert into public.hiking_events (organizer_id, trail_id, name, starts_at, max_participants)
  values ('a7000000-0000-4000-8000-00000000000a', 'e-alum', 'Old Hike', '2025-01-01 09:00-08', 5)$q$,
  '23514', 'Event date must be in the future.', 'TC-F8-04 past dates are rejected');
select throws_ok($q$insert into public.hiking_events (organizer_id, trail_id, name, starts_at, max_participants)
  values ('a7000000-0000-4000-8000-00000000000a', 'e-alum', '   ', now() + interval '18 days', 5)$q$,
  '23514', null, 'TC-F8-05 an event name is required');
select throws_ok($q$insert into public.hiking_events (organizer_id, trail_id, name, starts_at, max_participants)
  values ('a7000000-0000-4000-8000-00000000000a', 'e-alum', 'Zero', now() + interval '18 days', 0)$q$, '23514', null, 'TC-F8-06 max attendees 0 rejected');
select throws_ok($q$insert into public.hiking_events (organizer_id, trail_id, name, starts_at, max_participants)
  values ('a7000000-0000-4000-8000-00000000000a', 'e-alum', 'One', now() + interval '18 days', 1)$q$, '23514', null, 'TC-F8-06 max attendees 1 rejected');
select throws_ok($q$insert into public.hiking_events (organizer_id, trail_id, name, starts_at, max_participants)
  values ('a7000000-0000-4000-8000-00000000000a', 'e-alum', 'Big', now() + interval '18 days', 51)$q$, '23514', null, 'TC-F8-06 max attendees 51 rejected');
select throws_ok($q$insert into public.hiking_events (organizer_id, trail_id, name, starts_at, max_participants)
  values ('a7000000-0000-4000-8000-00000000000a', 'e-alum', 'Negative', now() + interval '18 days', -5)$q$, '23514', null, 'TC-F8-06 max attendees -5 rejected');
select throws_ok($q$insert into public.hiking_events (organizer_id, trail_id, name, starts_at, max_participants)
  values ('a7000000-0000-4000-8000-00000000000a', 'e-alum', 'Letters', now() + interval '18 days', 'abc')$q$, '22P02', null, 'TC-F8-06 max attendees must be a number');

-- TC-F8-02/03: join and leave.
select set_config('request.jwt.claims', '{"sub":"a7000000-0000-4000-8000-00000000000b","role":"authenticated"}', true);
select lives_ok($q$insert into public.event_participants (event_id, user_id)
  values ('e7000000-0000-4000-8000-000000000001', 'a7000000-0000-4000-8000-00000000000b')$q$, 'TC-F8-02 Hiker B joins');
select is((select attending_count from public.event_summaries where id = 'e7000000-0000-4000-8000-000000000001'), 2, 'TC-F8-02 count shows 2/10');
select throws_ok($q$insert into public.event_participants (event_id, user_id)
  values ('e7000000-0000-4000-8000-000000000001', 'a7000000-0000-4000-8000-00000000000b')$q$, '23505', null, 'FR024 a hiker cannot register twice');
select lives_ok($q$update public.event_participants set status = 'not_attending'
  where event_id = 'e7000000-0000-4000-8000-000000000001' and user_id = 'a7000000-0000-4000-8000-00000000000b'$q$, 'TC-F8-03 Hiker B leaves');
select is((select attending_count from public.event_summaries where id = 'e7000000-0000-4000-8000-000000000001'), 1, 'TC-F8-03 count shows 1/10');
with changed as (update public.hiking_events set name = 'Taken over' where id = 'e7000000-0000-4000-8000-000000000001' returning id)
select is((select count(*)::integer from changed), 0, 'Only the organizer can edit the event');

-- TC-F8-07: a full event.
select set_config('request.jwt.claims', '{"sub":"a7000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);
insert into public.hiking_events (id, organizer_id, trail_id, name, starts_at, max_participants)
values ('e7000000-0000-4000-8000-000000000002', 'a7000000-0000-4000-8000-00000000000a', 'e-alum', 'Small Group', now() + interval '12 days', 2);
select set_config('request.jwt.claims', '{"sub":"a7000000-0000-4000-8000-00000000000b","role":"authenticated"}', true);
insert into public.event_participants (event_id, user_id) values ('e7000000-0000-4000-8000-000000000002', 'a7000000-0000-4000-8000-00000000000b');
select set_config('request.jwt.claims', '{"sub":"a7000000-0000-4000-8000-00000000000e","role":"authenticated"}', true);
select throws_ok($q$insert into public.event_participants (event_id, user_id)
  values ('e7000000-0000-4000-8000-000000000002', 'a7000000-0000-4000-8000-00000000000e')$q$,
  '23514', 'This event is full.', 'TC-F8-07 New User cannot join a full event');

-- FR025: manage the event.
select set_config('request.jwt.claims', '{"sub":"a7000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);
select lives_ok($q$update public.hiking_events set description = 'Meet at the main lot.' where id = 'e7000000-0000-4000-8000-000000000002'$q$,
  'FR025 the organizer edits event details');
select throws_ok($q$update public.hiking_events set max_participants = 1 where id = 'e7000000-0000-4000-8000-000000000002'$q$,
  '23514', null, 'Capacity cannot drop below current attendees (or below 2)');
select lives_ok($q$insert into public.event_announcements (event_id, author_id, body)
  values ('e7000000-0000-4000-8000-000000000002', 'a7000000-0000-4000-8000-00000000000a', 'Bring 2 liters of water.')$q$,
  'FR025 the organizer posts an announcement');
select lives_ok($q$delete from public.event_participants
  where event_id = 'e7000000-0000-4000-8000-000000000002' and user_id = 'a7000000-0000-4000-8000-00000000000b'$q$,
  'FR025 the organizer removes a participant');
select is((select attending_count from public.event_summaries where id = 'e7000000-0000-4000-8000-000000000002'), 1, 'The removed participant no longer counts');
select throws_ok($q$update public.hiking_events set status = 'removed' where id = 'e7000000-0000-4000-8000-000000000002'$q$,
  '42501', null, 'Only admins can remove events');
select lives_ok($q$update public.hiking_events set status = 'cancelled' where id = 'e7000000-0000-4000-8000-000000000002'$q$,
  'FR025 the organizer cancels the event');

-- FR026 / FR007: upcoming and nearby events.
select set_config('request.jwt.claims', '{"sub":"a7000000-0000-4000-8000-00000000000e","role":"authenticated"}', true);
select is((select array_agg(name) from public.upcoming_events(p_trail_id => 'e-mission')), array['Saturday Sunrise Hike'],
  'FR007 upcoming events for a trail');
select is((select array_agg(name) from public.upcoming_events(p_near_latitude => 37.50, p_near_longitude => -121.88, p_radius_m => 5000)),
  array['Saturday Sunrise Hike'], 'FR026 nearby events exclude far and cancelled events');
select is((select count(*)::integer from public.event_announcements), 0, 'Announcements are only for organizers and attendees');

reset role;
select * from finish();
rollback;
