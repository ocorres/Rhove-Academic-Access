-- Rhove local test data: the class Test Setup (Test Cases document, Tables 2 and 3).
-- Loaded only by `supabase db reset` on a LOCAL stack. Never push this to a hosted project:
-- the passwords below are the published fictional test credentials. On a hosted project, create
-- test users through Supabase Auth (Dashboard or Admin API) instead.

-- Table 3 trails, their parks and the feed media are created by migration
-- 20261201008000_test_setup_catalog.sql, so they exist in every environment, including the hosted project.

-- ---------------------------------------------------------------------------
-- Table 2: test accounts (LOCAL ONLY). The admin username is rove_moderator because "rove_admin"
-- is a reserved username; sign in by email as the test document describes.
-- ---------------------------------------------------------------------------
insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                        confirmation_token, email_change, email_change_token_new, recovery_token)
select '00000000-0000-0000-0000-000000000000', v.id, 'authenticated', 'authenticated', v.email,
       extensions.crypt(v.password, extensions.gen_salt('bf')), now(),
       '{"provider":"email","providers":["email"]}',
       jsonb_build_object('username', v.username, 'display_name', v.display_name), now(), now(), '', '', '', ''
from (values
  ('00000000-0000-4000-8000-00000000000a'::uuid, 'hiker.a@rovetest.com', 'LocalOnlyTrail#9', 'hiker_a', 'Hiker A'),
  ('00000000-0000-4000-8000-00000000000b'::uuid, 'hiker.b@rovetest.com', 'LocalOnlyTrail#8', 'hiker_b', 'Hiker B'),
  ('00000000-0000-4000-8000-0000000000ad'::uuid, 'admin@rovetest.com', 'LocalOnlyAdmin#9', 'rove_moderator', 'Rove Admin')
) as v (id, email, password, username, display_name)
on conflict (id) do nothing;

insert into auth.identities (id, provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
select gen_random_uuid(), u.id::text, u.id,
       jsonb_build_object('sub', u.id::text, 'email', u.email, 'email_verified', true), 'email', now(), now(), now()
from auth.users u
where u.id in ('00000000-0000-4000-8000-00000000000a', '00000000-0000-4000-8000-00000000000b', '00000000-0000-4000-8000-0000000000ad')
  and not exists (select 1 from auth.identities i where i.user_id = u.id and i.provider = 'email');

insert into public.app_admins (user_id) values ('00000000-0000-4000-8000-0000000000ad') on conflict do nothing;

-- Both hikers: Easy to Moderate, 2 to 6 miles (difficulty stores the lower bound). Hiker A hikes with Max.
update public.user_preferences
set difficulty = 'easy', min_distance_m = 3218.688, max_distance_m = 9656.064,
    hikes_with_pets = (user_id = '00000000-0000-4000-8000-00000000000a'), completed = true,
    home_latitude = 37.3382, home_longitude = -121.8863
where user_id in ('00000000-0000-4000-8000-00000000000a', '00000000-0000-4000-8000-00000000000b');

insert into public.pets (owner_id, name, type)
select '00000000-0000-4000-8000-00000000000a', 'Max', 'Dog'
where not exists (select 1 from public.pets where owner_id = '00000000-0000-4000-8000-00000000000a');

-- Discoverable buddies with matching preferences (TC-F6-01).
insert into public.buddy_preferences (user_id, discoverable, preferred_difficulty, typical_distance_m, pace,
                                      pet_preference, availability, latitude, longitude, radius_m) values
  ('00000000-0000-4000-8000-00000000000a', true, 'moderate', 6437.376, 'moderate', 'no_preference',
   '{weekend_morning}', 37.3382, -121.8863, 16093.44),
  ('00000000-0000-4000-8000-00000000000b', true, 'moderate', 6437.376, 'moderate', 'no_preference',
   '{weekend_morning}', 37.3496, -121.8940, 16093.44)
on conflict (user_id) do nothing;
