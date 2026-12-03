-- Accounts, preferences, pets and public profiles (FR001-FR004; TC-F1, TC-F12-01, TC-F12-07).
-- Fictional identities only. Runs in a rolled-back transaction.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(26);
-- Run independently of supabase/seed.sql: remove the local seed rows inside this rolled-back transaction.
delete from auth.users where email like '%@rovetest.com';
delete from public.trail_media where object_path like 'app-bundle/%';
delete from public.trails where id in ('alum', 'mission', 'rancho', 'peaks');

-- Sign-up through Supabase Auth creates the profile from user metadata (TC-F1-01).
insert into auth.users (id, email, raw_user_meta_data) values
 ('a3000000-0000-4000-8000-000000000001', 'new.hiker@example.invalid', '{"username":"new_hiker","display_name":"New Hiker"}'),
 ('a3000000-0000-4000-8000-000000000002', 'emoji.name@example.invalid', '{"username":"jose_ob","display_name":"José 🥾 O''Brien"}'),
 ('a3000000-0000-4000-8000-000000000003', 'other@example.invalid', '{"username":"other_hiker"}'),
 ('a3000000-0000-4000-8000-000000000004', 'no-metadata@example.invalid', '{}');

select is((select name from public.profiles where id = 'a3000000-0000-4000-8000-000000000001'), 'New Hiker',
  'TC-F1-01 sign-up creates the profile with the display name');
select is((select count(*)::integer from public.user_preferences where user_id = 'a3000000-0000-4000-8000-000000000001'), 1,
  'A preferences row is created with the profile');
select is((select count(*)::integer from public.audit_log where action = 'account.created' and target_id = 'a3000000-0000-4000-8000-000000000001'), 1,
  'FR036 account creation is audited');
select is((select name from public.profiles where id = 'a3000000-0000-4000-8000-000000000002'), 'José 🥾 O''Brien',
  'TC-F1-11 emoji and apostrophes are stored exactly as typed');
select is((select count(*)::integer from public.profiles where id = 'a3000000-0000-4000-8000-000000000004'), 0,
  'Auth users without a username (fixtures, admin-created) do not get a profile automatically');
select throws_ok($q$insert into auth.users (id, email, raw_user_meta_data) values
  ('a3000000-0000-4000-8000-000000000005', 'copy@example.invalid', '{"username":"NEW_HIKER"}')$q$,
  '23505', null, 'TC-F1-02 a taken username (any case) fails the whole sign-up');
select throws_ok($q$insert into auth.users (id, email, raw_user_meta_data) values
  ('a3000000-0000-4000-8000-000000000006', 'long@example.invalid', '{"username":"abcdefghijklmnopqrstu"}')$q$,
  '23514', null, 'TC-F1-10 a 21-character username fails the sign-up');
select ok(not exists (select 1 from information_schema.columns
                      where table_schema = 'public' and column_name ilike '%password%'),
  'TC-F12-01 no application table stores passwords (Supabase Auth keeps only bcrypt hashes)');

select ok(has_function_privilege('anon', 'public.username_available(text)', 'execute')
          and not public.username_available('New_Hiker'), 'Username check before sign-up is available signed out and case-insensitive');
select ok(public.username_available('fresh_name'), 'An unused username is reported as available');
select ok(not has_table_privilege('anon', 'public.public_profiles', 'select'), 'Signed-out users cannot list profiles');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"a3000000-0000-4000-8000-000000000001","role":"authenticated"}', true);

-- TC-F1-08: preferences with a distance range, and a pet.
select lives_ok($q$update public.user_preferences
  set difficulty = 'moderate', min_distance_m = 4828.032, max_distance_m = 12874.752, hikes_with_pets = true
  where user_id = 'a3000000-0000-4000-8000-000000000001'$q$, 'TC-F1-08 save Moderate, 3 to 8 miles, hikes with pets');
select is((select difficulty || ' ' || round(min_distance_m / 1609.344) || '-' || round(max_distance_m / 1609.344)
           from public.user_preferences where user_id = 'a3000000-0000-4000-8000-000000000001'),
  'moderate 3-8', 'TC-F1-08 saved preferences read back');
select throws_ok($q$update public.user_preferences set min_distance_m = 20000
  where user_id = 'a3000000-0000-4000-8000-000000000001'$q$, '23514', null, 'Minimum distance cannot exceed maximum');
select lives_ok($q$insert into public.pets (owner_id, name, type)
  values ('a3000000-0000-4000-8000-000000000001', 'Luna', 'Dog')$q$, 'TC-F1-08 add pet Luna');
select throws_ok($q$insert into public.pets (owner_id, name, type)
  values ('a3000000-0000-4000-8000-000000000001', '   ', 'Dog')$q$, '23514', null, 'FR004 pet name is required');
select throws_ok($q$insert into public.pets (owner_id, name, type)
  values ('a3000000-0000-4000-8000-000000000003', 'Max', 'Dog')$q$, '42501', null, 'Cannot add a pet to another account');
select lives_ok($q$update public.profiles set avatar_path = 'a3000000-0000-4000-8000-000000000001/avatar.jpg'
  where id = 'a3000000-0000-4000-8000-000000000001'$q$, 'FR019 hikers can set a profile photo');
select is((select status from public.my_account_status()), 'active', 'New accounts are active');
select is((select warnings from public.my_account_status()), '[]'::jsonb, 'New accounts have no warnings');

-- Another hiker sees only public fields (TC-F12-07).
select set_config('request.jwt.claims', '{"sub":"a3000000-0000-4000-8000-000000000003","role":"authenticated"}', true);
select is((select username from public.public_profiles where id = 'a3000000-0000-4000-8000-000000000001'), 'new_hiker',
  'TC-F12-07 other hikers can see the username');
select ok(not exists (select 1 from information_schema.columns
                      where table_schema = 'public' and table_name = 'public_profiles'
                        and (column_name ilike '%email%' or column_name ilike '%password%')),
  'TC-F12-07 the public profile has no email or password field');
select is((select count(*)::integer from public.profiles where id = 'a3000000-0000-4000-8000-000000000001'), 0,
  'Full profile rows stay private to their owner');
select is((select count(*)::integer from public.pets where owner_id = 'a3000000-0000-4000-8000-000000000001'), 0,
  'Pets are private to their owner');
select is((select count(*)::integer from public.user_preferences where user_id = 'a3000000-0000-4000-8000-000000000001'), 0,
  'Preferences (including home location) are private');
select is((select count(*)::integer from public.audit_log), 0, 'Non-admins cannot read the audit log');

reset role;
select * from finish();
rollback;
