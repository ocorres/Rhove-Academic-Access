-- Login lockout hook, account enforcement and project-wide access hardening (FR035/FR036; TC-F12). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(16);
-- Run independently of supabase/seed.sql: remove the local seed rows inside this rolled-back transaction.
delete from auth.users where email like '%@rovetest.com';
delete from public.trail_media where object_path like 'app-bundle/%';
delete from public.trails where id in ('alum', 'mission', 'rancho', 'peaks');

insert into auth.users (id, email, raw_user_meta_data) values
 ('a9000000-0000-4000-8000-00000000000b', 'lock-b@example.invalid', '{"username":"hiker_b"}'),
 ('a9000000-0000-4000-8000-0000000000ad', 'lock-admin@example.invalid', '{"username":"rove_moderator"}');
insert into public.app_admins (user_id) values ('a9000000-0000-4000-8000-0000000000ad');

-- TC-F12-03: five wrong passwords lock the account for 15 minutes.
select is(public.hook_password_verification_attempt('{"user_id":"a9000000-0000-4000-8000-00000000000b","valid":false}') ->> 'decision',
  'continue', 'TC-F12-03 failed attempt 1 is allowed');
select public.hook_password_verification_attempt('{"user_id":"a9000000-0000-4000-8000-00000000000b","valid":false}') from generate_series(2, 4);
select is(public.hook_password_verification_attempt('{"user_id":"a9000000-0000-4000-8000-00000000000b","valid":false}') ->> 'message',
  'Too many attempts. Try again in 15 minutes.', 'TC-F12-03 the 5th failed attempt locks the account');
select is(public.hook_password_verification_attempt('{"user_id":"a9000000-0000-4000-8000-00000000000b","valid":true}') ->> 'decision',
  'reject', 'TC-F12-03 even the correct password is refused while locked');
update public.auth_login_failures set attempted_at = attempted_at - interval '16 minutes';
select is(public.hook_password_verification_attempt('{"user_id":"a9000000-0000-4000-8000-00000000000b","valid":true}') ->> 'decision',
  'continue', 'TC-F12-03 after 15 minutes the correct password works');
select is((select count(*)::integer from public.auth_login_failures where user_id = 'a9000000-0000-4000-8000-00000000000b'), 0,
  'A successful sign-in clears the failure count');
select is((select count(*)::integer from public.audit_log
           where action = 'auth.login_failed' and target_id = 'a9000000-0000-4000-8000-00000000000b'), 5, 'FR036 login failures are logged');
select is((select count(*)::integer from public.audit_log
           where action = 'auth.account_locked' and target_id = 'a9000000-0000-4000-8000-00000000000b'), 1, 'FR036 the lockout is logged');

-- Bans block sign-in at Supabase Auth; restoring clears it.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"a9000000-0000-4000-8000-0000000000ad","role":"authenticated"}', true);
select public.admin_moderate_user('a9000000-0000-4000-8000-00000000000b', 'ban', 'Spam account');
reset role;
select ok((select isfinite(banned_until) and banned_until > now() + interval '50 years' from auth.users where id = 'a9000000-0000-4000-8000-00000000000b'),
  'FR033 a ban also blocks sign-in in Supabase Auth');
select is((select username from public.public_profiles where id = 'a9000000-0000-4000-8000-00000000000b'), null,
  'Banned hikers disappear from public profiles');
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"a9000000-0000-4000-8000-0000000000ad","role":"authenticated"}', true);
select public.admin_moderate_user('a9000000-0000-4000-8000-00000000000b', 'restore', 'Appeal accepted');
reset role;
select ok((select banned_until is null from auth.users where id = 'a9000000-0000-4000-8000-00000000000b')
          and public.account_restriction('a9000000-0000-4000-8000-00000000000b') = 'active', 'FR033 restoring re-enables the account');

-- Project-wide hardening.
select is((select count(*)::integer from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity), 0,
  'Every public table has row level security');
select is((select count(*)::integer from information_schema.role_table_grants
           where grantee = 'anon' and table_schema = 'public'), 0, 'Signed-out users have no table or view access');
select is((select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')),
  array['username_available'], 'Signed-out users can call only the username availability check');
select ok(not has_function_privilege('authenticated', 'public.hook_password_verification_attempt(jsonb)', 'execute')
          and has_function_privilege('supabase_auth_admin', 'public.hook_password_verification_attempt(jsonb)', 'execute'),
  'Only Supabase Auth can call the login hook');
select ok(not has_function_privilege('authenticated', 'public.write_audit(text, text, text, jsonb, uuid)', 'execute'),
  'Clients cannot write audit entries directly');
select is((select count(*)::integer from pg_policies where schemaname = 'public' and policyname like 'active_account_%'), 60,
  'Suspended or banned accounts are blocked from writing to all 20 user tables');

select * from finish();
rollback;
