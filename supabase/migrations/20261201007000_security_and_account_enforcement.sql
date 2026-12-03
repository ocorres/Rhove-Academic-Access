-- Rhove functional release: login lockout and failure logging (FR035/FR036, TC-F12-03) and
-- enforcement of suspensions/bans on every user-writable table (FR033, TC-F11-06).
begin;

-- ---------------------------------------------------------------------------
-- Supabase Auth "password verification attempt" hook: after 5 failed sign-ins within 15 minutes the
-- account is locked for 15 minutes ("Too many attempts. Try again in 15 minutes."). Every failure is
-- written to the audit log. Enable with auth.hook.password_verification_attempt in config.jsonc
-- (locally) or Authentication > Hooks (hosted; plan-dependent).
-- ---------------------------------------------------------------------------
create table public.auth_login_failures (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  attempted_at timestamptz not null default now()
);
create index auth_login_failures_user_idx on public.auth_login_failures (user_id, attempted_at desc);
alter table public.auth_login_failures enable row level security;
revoke all on table public.auth_login_failures from public, anon, authenticated;

create function public.hook_password_verification_attempt(event jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := (event ->> 'user_id')::uuid;
  v_valid boolean := coalesce((event ->> 'valid')::boolean, false);
  v_recent integer;
  v_locked jsonb := jsonb_build_object('decision', 'reject',
    'message', 'Too many attempts. Try again in 15 minutes.', 'should_logout_user', false);
begin
  delete from public.auth_login_failures where user_id = v_user and attempted_at < now() - interval '1 day';
  select count(*) into v_recent from public.auth_login_failures
  where user_id = v_user and attempted_at > now() - interval '15 minutes';
  if v_recent >= 5 then
    return v_locked;
  end if;
  if not v_valid then
    insert into public.auth_login_failures (user_id) values (v_user);
    perform public.write_audit('auth.login_failed', 'user', v_user::text,
      jsonb_build_object('recent_failures', v_recent + 1), v_user);
    if v_recent + 1 >= 5 then
      perform public.write_audit('auth.account_locked', 'user', v_user::text, '{}', v_user);
      return v_locked;
    end if;
  else
    delete from public.auth_login_failures where user_id = v_user;
  end if;
  return jsonb_build_object('decision', 'continue');
end $$;
revoke all on function public.hook_password_verification_attempt(jsonb) from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'supabase_auth_admin') then
    execute 'grant usage on schema public to supabase_auth_admin';
    execute 'grant execute on function public.hook_password_verification_attempt(jsonb) to supabase_auth_admin';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Suspended or banned accounts cannot write anything (restrictive policies are ANDed with the
-- owner policies). Reads stay available so the app can show the suspension notice.
-- ---------------------------------------------------------------------------
do $$
declare t text; cmd text;
begin
  foreach t in array array[
    'profiles', 'user_preferences', 'pets', 'user_interactions', 'interested_trails', 'planned_hikes',
    'hike_sessions', 'gps_points', 'hazard_reports', 'trail_swipes', 'trail_user_media', 'trail_reviews',
    'buddy_preferences', 'buddy_requests', 'messages', 'hiking_events', 'event_participants',
    'event_announcements', 'trail_submissions', 'content_reports'] loop
    foreach cmd in array array['insert', 'update', 'delete'] loop
      if cmd = 'insert' then
        execute format('create policy active_account_%s on public.%I as restrictive for insert to authenticated
                          with check ((select public.is_active_account()))', cmd, t);
      else
        execute format('create policy active_account_%s on public.%I as restrictive for %s to authenticated
                          using ((select public.is_active_account()))', cmd, t, cmd);
      end if;
    end loop;
  end loop;
end $$;

commit;
