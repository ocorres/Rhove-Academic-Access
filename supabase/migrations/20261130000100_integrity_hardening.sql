-- Rhove functional classroom release: integrity hardening after PR #3 review.
-- 1. GPS points must fall inside their session's time window; completed sessions cannot be reopened.
-- 2. updated_at is maintained by the database, not the client.
-- 3. User-created rows may only reference trails the caller can see (published).
-- 4. Planned-hike positions are unique per user, checked at commit so reorders can swap positions.
begin;

-- 1a. Points: owner's session, observed within [started_at, ended_at].
-- Completed sessions still accept in-window points so an offline queue can upload after finishing.
drop policy point_insert on public.gps_points;
create policy point_insert on public.gps_points for insert to authenticated with check
  (exists(select 1 from public.hike_sessions s
          where s.id = session_id and s.user_id = (select auth.uid())
            and observed_at >= s.started_at
            and (s.ended_at is null or observed_at <= s.ended_at)));

-- 1b. A completed session's status and end time are final. Metrics may still be updated
-- (for example, recomputed after late in-window points arrive).
create function public.lock_completed_session() returns trigger
language plpgsql set search_path = '' as $$
begin
  if old.status = 'completed'
     and (new.status is distinct from old.status or new.ended_at is distinct from old.ended_at) then
    raise exception 'A completed hike session cannot be reopened or have its end time changed'
      using errcode = 'check_violation';
  end if;
  return new;
end $$;
revoke all on function public.lock_completed_session() from public, anon, authenticated;
create trigger hike_sessions_lock_completed before update on public.hike_sessions
  for each row execute function public.lock_completed_session();

-- 2. Server-maintained updated_at.
create function public.set_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;
revoke all on function public.set_updated_at() from public, anon, authenticated;
create trigger hike_sessions_updated_at before insert or update on public.hike_sessions
  for each row execute function public.set_updated_at();
create trigger planned_hikes_updated_at before insert or update on public.planned_hikes
  for each row execute function public.set_updated_at();
revoke update(updated_at) on public.hike_sessions from authenticated;
revoke update(updated_at) on public.planned_hikes from authenticated;

-- 3. Restrictive policies are ANDed with the owner policies. The subquery runs under the
-- caller's RLS, so unpublished and nonexistent trail ids fail the same way (no existence oracle).
do $$
declare t text;
begin
  foreach t in array array['interested_trails','planned_hikes','hike_sessions','user_interactions','hazard_reports']
  loop
    execute format(
      'create policy visible_trail_insert on public.%I as restrictive for insert to authenticated
         with check (exists(select 1 from public.trails tr where tr.id = trail_id))', t);
  end loop;
end $$;

-- 4. Unique order per user, deferred to commit so a single transaction can swap positions.
drop index public.planned_hikes_order_idx;
alter table public.planned_hikes add constraint planned_hikes_position_unique
  unique (user_id, position) deferrable initially deferred;

commit;
