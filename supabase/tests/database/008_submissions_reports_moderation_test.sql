-- Trail submissions, reports and admin moderation (FR027-FR034, FR036; TC-F9, TC-F10, TC-F11). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(44);
-- Run independently of supabase/seed.sql: remove the local seed rows inside this rolled-back transaction.
delete from auth.users where email like '%@rovetest.com';
delete from public.trail_media where object_path like 'app-bundle/%';
delete from public.trails where id in ('alum', 'mission', 'rancho', 'peaks');

insert into auth.users (id, email, raw_user_meta_data) values
 ('a8000000-0000-4000-8000-00000000000a', 'mod-a@example.invalid', '{"username":"hiker_a"}'),
 ('a8000000-0000-4000-8000-00000000000b', 'mod-b@example.invalid', '{"username":"hiker_b"}'),
 ('a8000000-0000-4000-8000-00000000000e', 'mod-e@example.invalid', '{"username":"new_hiker"}'),
 ('a8000000-0000-4000-8000-0000000000ad', 'mod-admin@example.invalid', '{"username":"rove_moderator"}');
insert into public.app_admins (user_id) values ('a8000000-0000-4000-8000-0000000000ad');
insert into public.parks (id, name, area, published) values ('m-park', 'Alum Rock Park', 'San Jose, CA', true);
insert into public.trails (id, park_id, name, city, difficulty, published) values
 ('m-alum', 'm-park', 'Alum Rock Loop', 'San Jose, CA', 'easy', true);
-- A review by new_hiker, an event by new_hiker, and an A-B buddy conversation with a message from B.
insert into public.trail_reviews (id, user_id, trail_id, rating, body) values
 ('d8000000-0000-4000-8000-000000000001', 'a8000000-0000-4000-8000-00000000000e', 'm-alum', 1, 'Buy cheap boots at spam.example');
insert into public.hiking_events (id, organizer_id, trail_id, name, starts_at, max_participants) values
 ('d8000000-0000-4000-8000-000000000002', 'a8000000-0000-4000-8000-00000000000e', 'm-alum', 'Event by new hiker', now() + interval '5 days', 5);
insert into public.buddy_preferences (user_id, discoverable) values
 ('a8000000-0000-4000-8000-00000000000a', true), ('a8000000-0000-4000-8000-00000000000b', true);
insert into public.buddy_requests (sender_id, receiver_id, status) values
 ('a8000000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-00000000000b', 'accepted');
insert into public.messages (id, conversation_id, sender_id, body)
select 'd8000000-0000-4000-8000-000000000003', c.id, 'a8000000-0000-4000-8000-00000000000b', 'Rude message' from public.conversations c;
insert into public.messages (conversation_id, sender_id, body)
select c.id, 'a8000000-0000-4000-8000-00000000000a', 'Private, unreported message' from public.conversations c;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"a8000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);

-- TC-F9: trail submission.
select lives_ok($q$insert into public.trail_submissions (id, submitted_by, name, location, distance_m, difficulty, dogs_allowed, parking)
  values ('f8000000-0000-4000-8000-000000000001', 'a8000000-0000-4000-8000-00000000000a', 'Coyote Creek Trail', 'Morgan Hill, CA',
          6437.376, 'easy', true, 'Street parking')$q$, 'TC-F9-01 submit a new trail');
select is((select status from public.trail_submissions where id = 'f8000000-0000-4000-8000-000000000001'), 'pending', 'TC-F9-01 it shows as Pending');
select throws_ok($q$insert into public.trail_submissions (submitted_by, name, location, distance_m, difficulty)
  values ('a8000000-0000-4000-8000-00000000000a', '', 'Morgan Hill, CA', 6437.376, 'easy')$q$, '23514', null, 'TC-F9-02 a trail name is required');
select throws_ok($q$insert into public.trail_submissions (submitted_by, name, location, distance_m, difficulty)
  values ('a8000000-0000-4000-8000-00000000000a', 'Alum Rock Loop', 'San Jose, CA', 4988.97, 'easy')$q$,
  '23505', 'This trail already exists.', 'TC-F9-03 an existing trail cannot be submitted again');
select throws_ok($q$insert into public.trail_submissions (submitted_by, name, location, distance_m, difficulty)
  values ('a8000000-0000-4000-8000-00000000000a', 'Zero Trail', 'Gilroy, CA', 0, 'easy')$q$, '23514', null, 'TC-F9-04 distance 0 rejected');
select throws_ok($q$insert into public.trail_submissions (submitted_by, name, location, distance_m, difficulty)
  values ('a8000000-0000-4000-8000-00000000000a', 'Negative Trail', 'Gilroy, CA', -3218.688, 'easy')$q$, '23514', null, 'TC-F9-04 distance -2 miles rejected');
select throws_ok($q$insert into public.trail_submissions (submitted_by, name, location, distance_m, difficulty)
  values ('a8000000-0000-4000-8000-00000000000a', 'Endless Trail', 'Gilroy, CA', 804672, 'easy')$q$, '23514', null, 'TC-F9-04 distance 500 miles rejected');
select throws_ok($q$update public.trail_submissions set status = 'approved' where id = 'f8000000-0000-4000-8000-000000000001'$q$,
  '42501', null, 'Submitters cannot approve their own trail');
insert into public.trail_submissions (id, submitted_by, name, location, distance_m, difficulty)
values ('f8000000-0000-4000-8000-000000000002', 'a8000000-0000-4000-8000-00000000000a', 'Test Trail Reject', 'Gilroy, CA', 3218.688, 'easy');

-- TC-F10: reports.
select lives_ok($q$insert into public.content_reports (reporter_id, target_type, target_user_id, reason, details)
  values ('a8000000-0000-4000-8000-00000000000a', 'user', 'a8000000-0000-4000-8000-00000000000e', 'harassment', 'Sent rude messages.')$q$,
  'TC-F10-01 report a user');
select lives_ok($q$insert into public.content_reports (reporter_id, target_type, target_review_id, reason)
  values ('a8000000-0000-4000-8000-00000000000a', 'review', 'd8000000-0000-4000-8000-000000000001', 'spam')$q$, 'TC-F10-02 report a review');
select is((select target_user_id from public.content_reports where target_type = 'review'), 'a8000000-0000-4000-8000-00000000000e'::uuid,
  'The review''s author is attached to the report automatically');
select lives_ok($q$insert into public.content_reports (reporter_id, target_type, target_message_id, reason)
  values ('a8000000-0000-4000-8000-00000000000a', 'message', 'd8000000-0000-4000-8000-000000000003', 'inappropriate_content')$q$,
  'TC-F10-03 report a message');
select lives_ok($q$insert into public.content_reports (reporter_id, target_type, target_event_id, reason)
  values ('a8000000-0000-4000-8000-00000000000a', 'event', 'd8000000-0000-4000-8000-000000000002', 'safety_concern')$q$, 'FR028 report an event');
select throws_ok($q$insert into public.content_reports (reporter_id, target_type, target_user_id)
  values ('a8000000-0000-4000-8000-00000000000a', 'user', 'a8000000-0000-4000-8000-00000000000b')$q$, '23502', null, 'TC-F10-04 a reason is required');
select throws_ok($q$insert into public.content_reports (reporter_id, target_type, target_user_id, reason)
  values ('a8000000-0000-4000-8000-00000000000a', 'user', 'a8000000-0000-4000-8000-00000000000b', 'boredom')$q$, '23514', null, 'FR030 only listed reasons are accepted');
select throws_ok($q$insert into public.content_reports (reporter_id, target_type, target_user_id, reason)
  values ('a8000000-0000-4000-8000-00000000000a', 'user', 'a8000000-0000-4000-8000-00000000000a', 'other')$q$, '23514', null, 'TC-F10-05 you cannot report yourself');
select throws_ok($q$insert into public.content_reports (reporter_id, target_type, target_user_id, reason)
  values ('a8000000-0000-4000-8000-00000000000a', 'user', 'a8000000-0000-4000-8000-00000000000e', 'harassment')$q$,
  '23505', 'You already reported this user.', 'TC-F10-06 the same user cannot be reported twice');
select is((select count(*)::integer from public.content_reports), 4, 'TC-F10-06 only one report per target is stored');

select set_config('request.jwt.claims', '{"sub":"a8000000-0000-4000-8000-00000000000e","role":"authenticated"}', true);
select throws_ok($q$insert into public.content_reports (reporter_id, target_type, target_message_id, reason)
  values ('a8000000-0000-4000-8000-00000000000e', 'message', 'd8000000-0000-4000-8000-000000000003', 'spam')$q$,
  '42501', null, 'Only conversation members can report a message');
select is((select count(*)::integer from public.content_reports), 0, 'Hikers see only their own reports');
select throws_ok($q$select * from public.admin_dashboard_counts()$q$, '42501', 'Access denied.', 'TC-F11-07 hikers cannot use admin tools');
select throws_ok($q$select public.admin_resolve_report('00000000-0000-4000-8000-000000000000', 'dismiss')$q$, '42501', 'Access denied.',
  'TC-F11-07 hikers cannot resolve reports');

-- TC-F11: admin.
select set_config('request.jwt.claims', '{"sub":"a8000000-0000-4000-8000-0000000000ad","role":"authenticated"}', true);
select is((select array[pending_trail_submissions, open_user_reports, open_review_reports, open_message_reports, open_event_reports]
           from public.admin_dashboard_counts()), array[2, 1, 1, 1, 1], 'TC-F11-01 the dashboard shows pending trails and reports');
select is((select count(*)::integer from public.messages), 1, 'Admins can read only the reported message');
select is((select email from public.admin_list_users('new_hiker')), 'mod-e@example.invalid', 'FR031 admins can look up user accounts');

select lives_ok($q$select public.admin_resolve_report(id, 'warn_user', 'Please keep messages respectful.')
  from public.content_reports where target_type = 'user'$q$, 'TC-F11-02 warn the user and resolve the report');
select is((select status from public.content_reports where target_type = 'user'), 'resolved', 'TC-F11-02 the report moves to Resolved');
select throws_ok($q$select public.admin_resolve_report(id, 'dismiss') from public.content_reports where target_type = 'user'$q$,
  '23514', 'This report was already resolved.', 'TC-F11-08 a second admin action on a closed report is refused');

select lives_ok($q$select public.admin_resolve_report(id, 'delete_content', 'Spam') from public.content_reports where target_type = 'review'$q$,
  'TC-F11-03 delete the reported review');
select is((select count(*)::integer from public.trail_review_feed where trail_id = 'm-alum'), 0, 'TC-F11-03 the review is gone from the trail');
select is((select review_count from public.trails where id = 'm-alum'), 0, 'The trail rating no longer counts the deleted review');
select is((select status from public.content_reports where target_type = 'review'), 'resolved', 'TC-F11-03 the report is marked resolved');

select is((select public.admin_review_trail_submission('f8000000-0000-4000-8000-000000000001', 'approve') like 'coyote-creek-trail-%'), true,
  'TC-F11-04 approve the submitted trail');
select throws_ok($q$select public.admin_review_trail_submission('f8000000-0000-4000-8000-000000000002', 'reject')$q$,
  '22023', 'Enter a reason for the submitter.', 'Rejections need a reason');
select lives_ok($q$select public.admin_review_trail_submission('f8000000-0000-4000-8000-000000000002', 'reject', 'Not enough detail.')$q$,
  'TC-F11-05 reject a submission with a reason');

select lives_ok($q$select public.admin_moderate_user('a8000000-0000-4000-8000-00000000000e', 'suspend', 'Repeated harassment', 7)$q$,
  'TC-F11-06 suspend new_hiker for 7 days');
select throws_ok($q$select public.admin_moderate_user('a8000000-0000-4000-8000-0000000000ad', 'ban', 'Oops')$q$,
  '23514', null, 'Admins cannot moderate their own account');
select cmp_ok((select count(*)::integer from public.audit_log where action in
  ('report.created', 'user.warning', 'report.warn_user', 'content.removed', 'trail_submission.approve',
   'trail_submission.reject', 'user.suspension')), '>=', 9, 'FR036 reports, admin actions, approvals and suspensions are audited');

-- Effects seen by the hikers.
select set_config('request.jwt.claims', '{"sub":"a8000000-0000-4000-8000-00000000000a","role":"authenticated"}', true);
select is((select array_agg(trail_id) from public.search_trails('Coyote Creek')) is not null, true, 'TC-F11-04 the approved trail is found in Search');
select is((select status || ': ' || review_note from public.trail_submissions where id = 'f8000000-0000-4000-8000-000000000002'),
  'rejected: Not enough detail.', 'TC-F11-05 the submitter sees "Rejected: Not enough detail."');
select is((select count(*)::integer from public.search_trails('Test Trail Reject')), 0, 'TC-F11-05 the rejected trail is not in Search');

select set_config('request.jwt.claims', '{"sub":"a8000000-0000-4000-8000-00000000000e","role":"authenticated"}', true);
select is((select jsonb_array_length(warnings) from public.my_account_status()), 1, 'TC-F11-02 new_hiker sees the warning at next login');
select ok((select status = 'suspended' and suspended_until between now() + interval '7 days' - interval '1 minute'
                                                          and now() + interval '7 days' + interval '1 minute'
           from public.my_account_status()), 'TC-F11-06 the app can show "Your account is suspended until" the date');
select throws_ok($q$insert into public.pets (owner_id, name, type) values ('a8000000-0000-4000-8000-00000000000e', 'Max', 'Dog')$q$,
  '42501', null, 'TC-F11-06 a suspended account cannot change anything');

reset role;
select * from finish();
rollback;
