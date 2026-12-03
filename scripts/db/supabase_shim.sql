-- Minimal stand-in for the Supabase objects the migrations and pgTAP tests rely on, so they can run on
-- plain PostgreSQL + PostGIS + pgTAP (CI and local checks). Never apply this to a Supabase project:
-- Supabase already provides these roles, the auth schema and auth.uid().
-- Roles are cluster-wide, so create them only once per server.
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin noinherit bypassrls; end if;
  if not exists (select 1 from pg_roles where rolname = 'supabase_auth_admin') then create role supabase_auth_admin nologin noinherit; end if;
end $$;
grant anon, authenticated, service_role to current_user;

create schema auth;
grant usage on schema auth to anon, authenticated, service_role;
-- Only the auth.users columns the migrations use: sign-up metadata and the ban timestamp.
create table auth.users (
  id uuid primary key,
  email text,
  raw_user_meta_data jsonb not null default '{}',
  banned_until timestamptz
);

-- Mirrors Supabase: the subject claim from request.jwt.claim.sub or request.jwt.claims.
create function auth.uid() returns uuid language sql stable as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$$;

-- Supabase grants API roles access to new public tables by default; migrations must revoke explicitly.
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
