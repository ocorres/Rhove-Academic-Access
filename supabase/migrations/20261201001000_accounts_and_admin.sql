-- Rhove functional release: accounts, profiles, pets and the admin/audit foundation.
-- Covers FR001-FR004 (registration, preferences, pets), FR031/FR033 groundwork (admins, sanctions)
-- and FR036 (audit log). Leaves the profiles username rule, its index and username_key() untouched.
begin;

-- ---------------------------------------------------------------------------
-- Audit log (FR036). Written only by trusted functions; readable by admins.
-- ---------------------------------------------------------------------------
create table public.audit_log (
  id bigint generated always as identity primary key,
  occurred_at timestamptz not null default now(),
  actor_id uuid,
  action text not null check (length(action) between 1 and 80),
  target_type text,
  target_id text,
  details jsonb not null default '{}' check (jsonb_typeof(details) = 'object')
);
create index audit_log_occurred_idx on public.audit_log (occurred_at desc);
create index audit_log_action_idx on public.audit_log (action, occurred_at desc);

create function public.write_audit(p_action text, p_target_type text default null,
                                   p_target_id text default null, p_details jsonb default '{}',
                                   p_actor uuid default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.audit_log (actor_id, action, target_type, target_id, details)
  values (coalesce(p_actor, (select auth.uid())), p_action, p_target_type, p_target_id, coalesce(p_details, '{}'));
$$;
revoke all on function public.write_audit(text, text, text, jsonb, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Admins. Not client-writable; granted by trusted maintenance (SQL editor/seed).
-- ---------------------------------------------------------------------------
create table public.app_admins (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  granted_at timestamptz not null default now(),
  granted_by uuid references public.profiles(id) on delete set null
);

create function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.app_admins a where a.user_id = (select auth.uid()));
$$;
revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

-- ---------------------------------------------------------------------------
-- Account sanctions (FR033): warnings, suspensions, bans and restorations.
-- The latest suspension/ban/restore decides the account state; warnings never restrict.
-- ---------------------------------------------------------------------------
create table public.user_sanctions (
  id uuid primary key default gen_random_uuid(),
  seq bigint generated always as identity unique,  -- strict order, even within one transaction
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('warning', 'suspension', 'ban', 'restore')),
  reason text not null check (length(btrim(reason)) between 1 and 1000),
  starts_at timestamptz not null default now(),
  ends_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  related_report_id uuid,
  acknowledged_at timestamptz,
  created_at timestamptz not null default now(),
  check ((kind = 'suspension') = (ends_at is not null)),
  check (ends_at is null or ends_at > starts_at)
);
create index user_sanctions_user_idx on public.user_sanctions (user_id, created_at desc);

-- 'active', 'suspended' or 'banned' for any user (used by policies, views and admin tools).
create function public.account_restriction(p_user uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case
      when s.kind = 'ban' then 'banned'
      when s.kind = 'suspension' and s.ends_at > now() then 'suspended'
      else 'active' end
    from public.user_sanctions s
    where s.user_id = p_user and s.kind in ('suspension', 'ban', 'restore')
    order by s.seq desc
    limit 1), 'active');
$$;
revoke all on function public.account_restriction(uuid) from public, anon, authenticated;

create function public.is_active_account() returns boolean
language sql stable security definer set search_path = '' as $$
  select public.account_restriction((select auth.uid())) = 'active';
$$;
revoke all on function public.is_active_account() from public, anon;
grant execute on function public.is_active_account() to authenticated;

-- What the app shows after login: suspension end, ban, and unacknowledged warnings (TC-F11-02/06).
create function public.my_account_status()
returns table (status text, suspended_until timestamptz, warnings jsonb)
language sql stable security definer set search_path = '' as $$
  select public.account_restriction((select auth.uid())),
         (select s.ends_at from public.user_sanctions s
           where s.user_id = (select auth.uid()) and s.kind = 'suspension' and s.ends_at > now()
           order by s.seq desc limit 1),
         coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'reason', s.reason, 'issued_at', s.created_at)
                                    order by s.created_at)
                   from public.user_sanctions s
                   where s.user_id = (select auth.uid()) and s.kind = 'warning' and s.acknowledged_at is null),
                  '[]'::jsonb);
$$;
revoke all on function public.my_account_status() from public, anon;
grant execute on function public.my_account_status() to authenticated;

create function public.acknowledge_warning(p_sanction uuid) returns void
language sql security definer set search_path = '' as $$
  update public.user_sanctions set acknowledged_at = now()
  where id = p_sanction and user_id = (select auth.uid()) and kind = 'warning' and acknowledged_at is null;
$$;
revoke all on function public.acknowledge_warning(uuid) from public, anon;
grant execute on function public.acknowledge_warning(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Profiles: avatar (FR019 photo), automatic creation from Supabase Auth sign-up (FR001).
-- ---------------------------------------------------------------------------
alter table public.profiles
  add column avatar_path text check (avatar_path is null or length(avatar_path) between 1 and 300);
grant insert (avatar_path), update (avatar_path) on public.profiles to authenticated;

-- Sign-up passes {"username": ..., "display_name": ...} as user metadata. An invalid or taken
-- username makes the Auth sign-up fail atomically, so no half-created account remains.
create function public.handle_new_auth_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_username text := nullif(btrim(new.raw_user_meta_data ->> 'username'), '');
  v_name text := coalesce(nullif(btrim(new.raw_user_meta_data ->> 'display_name'), ''),
                          nullif(btrim(new.raw_user_meta_data ->> 'name'), ''));
begin
  if v_username is not null then
    insert into public.profiles (id, name, username) values (new.id, coalesce(v_name, v_username), v_username);
  end if;
  return new;
end $$;
revoke all on function public.handle_new_auth_user() from public, anon, authenticated;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_auth_user();

-- Every profile gets a preferences row and an audit entry.
create function public.handle_new_profile() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.user_preferences (user_id) values (new.id) on conflict (user_id) do nothing;
  perform public.write_audit('account.created', 'user', new.id::text,
                             jsonb_build_object('username', new.username), new.id);
  return new;
end $$;
revoke all on function public.handle_new_profile() from public, anon, authenticated;
create trigger profiles_after_insert after insert on public.profiles
  for each row execute function public.handle_new_profile();

-- Pre-sign-up availability check (case-insensitive). Usernames are public, so this leaks nothing new.
create function public.username_available(p_username text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from public.profiles p where lower(p.username) = lower(btrim(p_username)));
$$;
revoke all on function public.username_available(text) from public;
grant execute on function public.username_available(text) to anon, authenticated;

-- Whether a profile is publicly visible (not banned). Exposes nothing beyond what public_profiles shows;
-- callable by signed-in users because functions inside a view run with the reader's execute rights.
create function public.profile_is_visible(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.account_restriction(p_user) <> 'banned';
$$;
revoke all on function public.profile_is_visible(uuid) from public, anon;
grant execute on function public.profile_is_visible(uuid) to authenticated;

-- Safe public projection of other hikers (no email, no preferences, no location). TC-F12-07.
-- Runs with the owner's rights so other users' public fields are readable while profiles RLS stays own-only.
create view public.public_profiles with (security_invoker = false) as
  select p.id, p.username, p.name as display_name, p.avatar_path, p.created_at
  from public.profiles p
  where public.profile_is_visible(p.id);
revoke all on public.public_profiles from public, anon, authenticated;
grant select on public.public_profiles to authenticated;

-- ---------------------------------------------------------------------------
-- Preferences (FR003): distance range, pets, home area for matching (owner-only).
-- ---------------------------------------------------------------------------
alter table public.user_preferences
  add column min_distance_m double precision
    check (min_distance_m is null or (min_distance_m > 0 and min_distance_m <= max_distance_m)),
  add column hikes_with_pets boolean not null default false,
  add column home_latitude double precision check (home_latitude between -90 and 90),
  add column home_longitude double precision check (home_longitude between -180 and 180),
  add column search_radius_m double precision not null default 40233.6
    check (search_radius_m > 0 and search_radius_m <= 500000),
  add column home_location extensions.geography(Point, 4326) generated always as
    (extensions.st_setsrid(extensions.st_makepoint(home_longitude, home_latitude), 4326)::extensions.geography) stored,
  add column updated_at timestamptz not null default now(),
  add constraint user_preferences_home_pair check ((home_latitude is null) = (home_longitude is null));
grant update (min_distance_m, hikes_with_pets, home_latitude, home_longitude, search_radius_m)
  on public.user_preferences to authenticated;
create trigger user_preferences_updated_at before update on public.user_preferences
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Pets (FR004).
-- ---------------------------------------------------------------------------
create table public.pets (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 50),
  type text not null check (length(btrim(type)) between 1 and 30),
  created_at timestamptz not null default now()
);
create index pets_owner_idx on public.pets (owner_id);

-- ---------------------------------------------------------------------------
-- Default deny, then explicit grants and policies.
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['audit_log', 'app_admins', 'user_sanctions', 'pets'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
  end loop;
end $$;

grant select on public.audit_log, public.app_admins to authenticated;
create policy audit_admin_read on public.audit_log for select to authenticated using ((select public.is_admin()));
create policy admins_admin_read on public.app_admins for select to authenticated using ((select public.is_admin()));

grant select on public.user_sanctions to authenticated;
create policy sanctions_owner_read on public.user_sanctions for select to authenticated
  using ((select auth.uid()) = user_id or (select public.is_admin()));

grant select, delete, insert (id, owner_id, name, type), update (name, type) on public.pets to authenticated;
create policy pets_owner_read on public.pets for select to authenticated using ((select auth.uid()) = owner_id);
create policy pets_owner_insert on public.pets for insert to authenticated with check ((select auth.uid()) = owner_id);
create policy pets_owner_update on public.pets for update to authenticated
  using ((select auth.uid()) = owner_id) with check ((select auth.uid()) = owner_id);
create policy pets_owner_delete on public.pets for delete to authenticated using ((select auth.uid()) = owner_id);

-- Admins can list user accounts (FR031); profiles otherwise stay own-only.
create policy profile_admin_read on public.profiles for select to authenticated using ((select public.is_admin()));

commit;
