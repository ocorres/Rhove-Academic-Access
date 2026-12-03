-- Rhove functional classroom release: initial schema.
-- Apply to a dedicated Supabase project after local verification.
-- Catalog writes and verification are trusted-importer only.
begin;

create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
-- Fail explicitly if an existing installation uses another schema.
do $$
begin
  if not exists (
    select 1 from pg_extension e join pg_namespace n on n.oid=e.extnamespace
    where e.extname='postgis' and n.nspname='extensions'
  ) then
    raise exception 'Rhove expects PostGIS in extensions; review existing installation';
  end if;
end $$;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 100),
  username text not null check (
    username ~ '^[a-zA-Z0-9_]{3,20}$'
    and lower(username) not in ('admin','rhove','support','rove_admin')
    and translate(lower(username),'01345_','oieas') !~ '(fuck|shit|bitch|porn|penis|vagina|cunt|asshole)'
  ),
  created_at timestamptz not null default now()
);
create unique index profiles_username_ci on public.profiles(lower(username));

create table public.user_preferences (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  experience text not null default 'New to hiking',
  difficulty text not null default 'easy' check (difficulty in ('easy','moderate','hard')),
  max_distance_m double precision not null default 9656.064 check (max_distance_m > 0 and max_distance_m < 'Infinity'::float8),
  area text not null default '',
  dog_friendly boolean not null default false,
  accessible boolean not null default false,
  motivations text[] not null default '{}',
  top_priorities text[] not null default '{}' check (cardinality(top_priorities) <= 3),
  completed boolean not null default false,
  check (top_priorities <@ motivations)
);

create table public.parks (
  id text primary key,
  name text not null,
  area text not null,
  timezone text not null default 'America/Los_Angeles',
  source_url text,
  verified_at timestamptz,
  hours_note text,
  published boolean not null default false
);
create table public.trails (
  id text primary key,
  park_id text not null references public.parks(id),
  name text not null,
  city text not null,
  difficulty text check (difficulty in ('easy','moderate','hard')),
  distance_m double precision check (distance_m > 0 and distance_m < 'Infinity'::float8),
  ascent_m double precision check (ascent_m >= 0 and ascent_m < 'Infinity'::float8),
  dogs_allowed boolean,
  accessible boolean,
  rating double precision check (rating between 0 and 5),
  summary text not null default '',
  parking text,
  tags text[] not null default '{}',
  latitude double precision check (latitude between -90 and 90),
  longitude double precision check (longitude between -180 and 180),
  trailhead extensions.geography(Point,4326) generated always as
    (extensions.st_setsrid(extensions.st_makepoint(longitude,latitude),4326)::extensions.geography) stored,
  source_url text,
  license text,
  verified_at timestamptz,
  published boolean not null default false,
  check ((latitude is null) = (longitude is null)),
  check (verified_at is null or (source_url is not null and latitude is not null))
);
create index trails_park_idx on public.trails(park_id);
create index trails_trailhead_gist on public.trails using gist(trailhead);

create table public.trail_routes (
  id uuid primary key default gen_random_uuid(),
  trail_id text not null references public.trails(id),
  revision integer not null check (revision >= 1),
  geometry extensions.geometry(LineString,4326) not null,
  length_m double precision not null check (length_m > 0 and length_m < 'Infinity'::float8),
  source_url text not null,
  license text not null,
  verified_at timestamptz,
  published boolean not null default false,
  unique(trail_id, revision),
  unique(id, trail_id),
  check (not extensions.st_isempty(geometry) and extensions.st_isvalid(geometry)
     and extensions.st_npoints(geometry) >= 2
     and extensions.st_xmin(geometry) >= -180 and extensions.st_xmax(geometry) <= 180
     and extensions.st_ymin(geometry) >= -90 and extensions.st_ymax(geometry) <= 90)
);
create index trail_routes_geometry_gist on public.trail_routes using gist(geometry);

create table public.trail_media (
  id text primary key,
  trail_id text not null references public.trails(id),
  kind text not null check (kind in ('photo','video')),
  object_path text,
  media_url text,
  caption text not null default '',
  credit text not null,
  license text not null,
  published boolean not null default false,
  unique(id,trail_id),
  check ((object_path is null) <> (media_url is null))
);
create index trail_media_trail_idx on public.trail_media(trail_id);

create table public.user_interactions (
  id uuid primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  trail_id text not null references public.trails(id),
  post_id text not null,
  action text not null check (action in ('like','pass','skip','view')),
  playback_fraction double precision check (playback_fraction between 0 and 1),
  occurred_at timestamptz not null,
  foreign key(post_id,trail_id) references public.trail_media(id,trail_id)
);
create index user_interactions_owner_idx on public.user_interactions(user_id,occurred_at);

create table public.interested_trails (
  user_id uuid not null references public.profiles(id) on delete cascade,
  trail_id text not null references public.trails(id),
  added_at timestamptz not null default now(),
  primary key(user_id,trail_id)
);
create table public.planned_hikes (
  user_id uuid not null references public.profiles(id) on delete cascade,
  trail_id text not null references public.trails(id),
  scheduled_at timestamptz,
  position integer not null check(position >= 0),
  preparation jsonb check (preparation is null or jsonb_typeof(preparation)='object'),
  updated_at timestamptz not null default now(),
  primary key(user_id,trail_id)
);
create index planned_hikes_order_idx on public.planned_hikes(user_id,position);

create table public.hike_sessions (
  id uuid primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  trail_id text not null references public.trails(id),
  route_id uuid,
  started_at timestamptz not null,
  ended_at timestamptz,
  status text not null check (status in ('active','paused','completed')),
  elapsed_seconds bigint not null default 0 check(elapsed_seconds >= 0),
  active_seconds bigint not null default 0 check(active_seconds between 0 and elapsed_seconds),
  moving_seconds bigint check(moving_seconds between 0 and active_seconds),
  distance_m double precision not null default 0 check(distance_m >= 0 and distance_m < 'Infinity'::float8),
  ascent_m double precision not null default 0 check(ascent_m >= 0 and ascent_m < 'Infinity'::float8),
  updated_at timestamptz not null default now(),
  foreign key(route_id,trail_id) references public.trail_routes(id,trail_id),
  check ((status='completed') = (ended_at is not null)),
  check (ended_at is null or ended_at >= started_at)
);
create index hike_sessions_owner_idx on public.hike_sessions(user_id,started_at desc);
create table public.gps_points (
  session_id uuid not null references public.hike_sessions(id) on delete cascade,
  sequence bigint not null check(sequence >= 0),
  segment integer not null check(segment >= 0),
  observed_at timestamptz not null,
  latitude double precision not null check(latitude between -90 and 90),
  longitude double precision not null check(longitude between -180 and 180),
  location extensions.geography(Point,4326) generated always as
    (extensions.st_setsrid(extensions.st_makepoint(longitude,latitude),4326)::extensions.geography) stored,
  horizontal_accuracy_m double precision not null check(horizontal_accuracy_m >= 0 and horizontal_accuracy_m < 'Infinity'::float8),
  vertical_accuracy_m double precision check(vertical_accuracy_m >= 0 and vertical_accuracy_m < 'Infinity'::float8),
  altitude_m double precision check(altitude_m > '-Infinity'::float8 and altitude_m < 'Infinity'::float8),
  primary key(session_id,sequence)
);
create table public.hazard_reports (
  id uuid primary key,
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  trail_id text not null references public.trails(id),
  category text not null check(category in ('vegetation','wildlife','surface','water','damage','access','congestion','other')),
  latitude double precision not null check(latitude between -90 and 90),
  longitude double precision not null check(longitude between -180 and 180),
  location extensions.geography(Point,4326) generated always as
    (extensions.st_setsrid(extensions.st_makepoint(longitude,latitude),4326)::extensions.geography) stored,
  observed_at timestamptz not null,
  description text not null default '' check(length(description) <= 1000),
  expires_at timestamptz,
  moderation_status text not null default 'pending' check(moderation_status in ('pending','published','rejected','cleared')),
  created_at timestamptz not null default now(),
  check(expires_at is null or expires_at > observed_at)
);
create index hazard_reports_owner_idx on public.hazard_reports(reporter_id);
create index hazard_reports_trail_idx on public.hazard_reports(trail_id,observed_at);

-- Default deny: revoke Supabase's possible default table grants for app roles.
-- Do not expose raw reports to other users; a separate moderated projection
-- will be built in a later migration. No client may assign moderation status.
do $$
declare t text;
begin
  foreach t in array array['profiles','user_preferences','parks','trails','trail_routes','trail_media',
    'user_interactions','interested_trails','planned_hikes','hike_sessions','gps_points','hazard_reports']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
  end loop;
end $$;

grant usage on schema extensions to authenticated;
grant select on public.parks, public.trails, public.trail_routes, public.trail_media to authenticated;
create policy park_read on public.parks for select to authenticated using (published);
create policy trail_read on public.trails for select to authenticated using (published and exists
  (select 1 from public.parks p where p.id=park_id));
create policy route_read on public.trail_routes for select to authenticated using (published and exists
  (select 1 from public.trails t where t.id=trail_id));
create policy media_read on public.trail_media for select to authenticated using (published and exists
  (select 1 from public.trails t where t.id=trail_id));

grant select on public.profiles to authenticated;
grant insert(id,name,username), update(name,username) on public.profiles to authenticated;
create policy profile_read on public.profiles for select to authenticated using ((select auth.uid())=id);
create policy profile_insert on public.profiles for insert to authenticated with check ((select auth.uid())=id);
create policy profile_update on public.profiles for update to authenticated using ((select auth.uid())=id) with check ((select auth.uid())=id);
-- Account deletion is an Auth-admin operation, not direct profile deletion.

-- All direct-owner tables: policies constrain rows; column grants constrain edits.
do $$
declare t text;
begin
  foreach t in array array['user_preferences','user_interactions','interested_trails','planned_hikes','hike_sessions']
  loop
    execute format('create policy owner_read on public.%I for select to authenticated using ((select auth.uid())=user_id)', t);
    execute format('create policy owner_insert on public.%I for insert to authenticated with check ((select auth.uid())=user_id)', t);
    execute format('create policy owner_update on public.%I for update to authenticated using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id)', t);
    execute format('create policy owner_delete on public.%I for delete to authenticated using ((select auth.uid())=user_id)', t);
    execute format('grant select, delete on public.%I to authenticated', t);
  end loop;
end $$;
grant insert, update(experience,difficulty,max_distance_m,area,dog_friendly,accessible,motivations,top_priorities,completed)
  on public.user_preferences to authenticated;
grant insert on public.user_interactions to authenticated;
grant insert on public.interested_trails to authenticated;
grant insert, update(scheduled_at,position,preparation,updated_at) on public.planned_hikes to authenticated;
grant insert, update(ended_at,status,elapsed_seconds,active_seconds,moving_seconds,distance_m,ascent_m,updated_at)
  on public.hike_sessions to authenticated;

-- Points can be inserted only into a session visible to (and owned by) the caller.
-- Append-only; retry with ON CONFLICT DO NOTHING, not a point rewrite.
grant select, delete on public.gps_points to authenticated;
grant insert(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m,vertical_accuracy_m,altitude_m)
  on public.gps_points to authenticated;
create policy point_read on public.gps_points for select to authenticated using
  (exists(select 1 from public.hike_sessions s where s.id=session_id and s.user_id=(select auth.uid())));
create policy point_insert on public.gps_points for insert to authenticated with check
  (exists(select 1 from public.hike_sessions s where s.id=session_id and s.user_id=(select auth.uid())));
create policy point_delete on public.gps_points for delete to authenticated using
  (exists(select 1 from public.hike_sessions s where s.id=session_id and s.user_id=(select auth.uid())));

grant select on public.hazard_reports to authenticated;
grant insert(id,reporter_id,trail_id,category,latitude,longitude,observed_at,description)
  on public.hazard_reports to authenticated;
create policy report_read on public.hazard_reports for select to authenticated using ((select auth.uid())=reporter_id);
create policy report_insert on public.hazard_reports for insert to authenticated with check
  ((select auth.uid())=reporter_id and moderation_status='pending' and expires_at is null);
-- No client editing/moderation/deletion until the report lifecycle is designed.
-- Auth-user deletion cascades through owned private rows.

commit;
