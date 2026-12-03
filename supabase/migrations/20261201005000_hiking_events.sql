-- Rhove functional release: group hiking events (FR023-FR026, TC-F8).
begin;

-- Name required (TC-F8-05), 2-50 attendees (TC-F8-06), future start (TC-F8-04, enforced by trigger).
-- Organizers may cancel; only admins may remove (FR034).
create table public.hiking_events (
  id uuid primary key default gen_random_uuid(),
  organizer_id uuid not null references public.profiles(id) on delete cascade,
  trail_id text not null references public.trails(id),
  name text not null check (length(btrim(name)) between 1 and 100),
  starts_at timestamptz not null,
  difficulty text check (difficulty in ('easy', 'moderate', 'hard')),
  max_participants integer not null check (max_participants between 2 and 50),
  description text not null default '' check (char_length(description) <= 2000),
  requirements text not null default '' check (char_length(requirements) <= 1000),
  status text not null default 'scheduled' check (status in ('scheduled', 'cancelled', 'removed')),
  removed_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index hiking_events_trail_idx on public.hiking_events (trail_id, starts_at);
create index hiking_events_upcoming_idx on public.hiking_events (starts_at) where status = 'scheduled';
create index hiking_events_organizer_idx on public.hiking_events (organizer_id, starts_at desc);

create table public.event_participants (
  event_id uuid not null references public.hiking_events(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'attending' check (status in ('attending', 'not_attending')),
  joined_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
create index event_participants_user_idx on public.event_participants (user_id, status);

create table public.event_announcements (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.hiking_events(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000 and body ~ '[^[:space:]]'),
  created_at timestamptz not null default now()
);
create index event_announcements_event_idx on public.event_announcements (event_id, created_at desc);

create function public.event_attending_count(p_event uuid) returns integer
language sql stable security definer set search_path = '' as $$
  select count(*)::integer from public.event_participants p where p.event_id = p_event and p.status = 'attending';
$$;
revoke all on function public.event_attending_count(uuid) from public, anon;
grant execute on function public.event_attending_count(uuid) to authenticated;

create function public.hiking_events_before_write() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' or new.starts_at is distinct from old.starts_at then
    if new.starts_at <= now() then
      raise exception 'Event date must be in the future.' using errcode = 'check_violation';
    end if;
  end if;
  if new.difficulty is null then
    select t.difficulty into new.difficulty from public.trails t where t.id = new.trail_id;
  end if;
  if tg_op = 'UPDATE' then
    if new.status = 'removed' and old.status <> 'removed' and not public.is_admin() then
      raise exception 'Only an admin can remove an event.' using errcode = '42501';
    end if;
    if old.status <> 'scheduled' and new.status = 'scheduled' and not public.is_admin() then
      raise exception 'A cancelled event cannot be reopened.' using errcode = 'check_violation';
    end if;
    if new.max_participants < public.event_attending_count(new.id) then
      raise exception 'Max attendees cannot be lower than the current number of attendees.' using errcode = 'check_violation';
    end if;
    new.updated_at := now();
  end if;
  return new;
end $$;
revoke all on function public.hiking_events_before_write() from public, anon, authenticated;
create trigger hiking_events_before_write before insert or update on public.hiking_events
  for each row execute function public.hiking_events_before_write();

-- The organizer attends their own event, so a 10-person event shows 1/10 at creation (TC-F8-01/02).
create function public.hiking_events_after_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.event_participants (event_id, user_id, status) values (new.id, new.organizer_id, 'attending');
  return new;
end $$;
revoke all on function public.hiking_events_after_insert() from public, anon, authenticated;
create trigger hiking_events_after_insert after insert on public.hiking_events
  for each row execute function public.hiking_events_after_insert();

-- FR024 join checks: event open and in the future, not already attending, and capacity available.
-- The event row is locked so two last-minute joins cannot both take the final spot (TC-F8-07).
create function public.event_participants_before_write() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_event public.hiking_events;
begin
  if new.status = 'attending' and (tg_op = 'INSERT' or old.status <> 'attending') then
    select * into v_event from public.hiking_events e where e.id = new.event_id for update;
    if v_event.status <> 'scheduled' then
      raise exception 'This event is no longer open.' using errcode = 'check_violation';
    end if;
    if v_event.starts_at <= now() then
      raise exception 'This event has already started.' using errcode = 'check_violation';
    end if;
    if public.event_attending_count(new.event_id) >= v_event.max_participants then
      raise exception 'This event is full.' using errcode = 'check_violation';
    end if;
  end if;
  if tg_op = 'UPDATE' then new.updated_at := now(); end if;
  return new;
end $$;
revoke all on function public.event_participants_before_write() from public, anon, authenticated;
create trigger event_participants_before_write before insert or update on public.event_participants
  for each row execute function public.event_participants_before_write();

create function public.is_event_organizer(p_event uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.hiking_events e where e.id = p_event and e.organizer_id = (select auth.uid()));
$$;
revoke all on function public.is_event_organizer(uuid) from public, anon;
grant execute on function public.is_event_organizer(uuid) to authenticated;  -- used by policies; answers only for the caller

create function public.is_event_attendee(p_event uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.event_participants p
                 where p.event_id = p_event and p.user_id = (select auth.uid()) and p.status = 'attending');
$$;
revoke all on function public.is_event_attendee(uuid) from public, anon;
grant execute on function public.is_event_attendee(uuid) to authenticated;  -- used by policies; answers only for the caller

-- Event cards with attendee counts and organizer usernames. Runs with the caller's rights.
create view public.event_summaries with (security_invoker = true) as
  select e.id, e.name, e.trail_id, t.name as trail_name, t.city, e.starts_at, e.difficulty, e.max_participants,
         public.event_attending_count(e.id) as attending_count, e.description, e.requirements, e.status,
         e.organizer_id, pp.username as organizer_username, e.created_at, e.updated_at
  from public.hiking_events e
  join public.trails t on t.id = e.trail_id
  left join public.public_profiles pp on pp.id = e.organizer_id;
revoke all on public.event_summaries from public, anon, authenticated;
grant select on public.event_summaries to authenticated;

-- FR026 / FR007: upcoming events near a point and/or for one trail, soonest first.
create function public.upcoming_events(
  p_trail_id text default null, p_near_latitude double precision default null,
  p_near_longitude double precision default null, p_radius_m double precision default 40233.6,
  p_limit integer default 50)
returns table (event_id uuid, name text, trail_id text, trail_name text, starts_at timestamptz, difficulty text,
               max_participants integer, attending_count integer, organizer_username text,
               distance_from_point_m double precision)
language sql stable security invoker set search_path = '' as $$
  with q as (
    select case when p_near_latitude is not null and p_near_longitude is not null then
      extensions.st_setsrid(extensions.st_makepoint(p_near_longitude, p_near_latitude), 4326)::extensions.geography end as point)
  select s.id, s.name, s.trail_id, s.trail_name, s.starts_at, s.difficulty, s.max_participants, s.attending_count,
         s.organizer_username,
         case when q.point is not null and t.trailhead is not null then extensions.st_distance(t.trailhead, q.point) end
  from public.event_summaries s join public.trails t on t.id = s.trail_id, q
  where s.status = 'scheduled' and s.starts_at > now()
    and (p_trail_id is null or s.trail_id = p_trail_id)
    and (q.point is null or (t.trailhead is not null and extensions.st_dwithin(t.trailhead, q.point, coalesce(p_radius_m, 40233.6))))
  order by s.starts_at
  limit greatest(1, least(coalesce(p_limit, 50), 200));
$$;
revoke all on function public.upcoming_events(text, double precision, double precision, double precision, integer) from public, anon;
grant execute on function public.upcoming_events(text, double precision, double precision, double precision, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- Grants and policies.
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['hiking_events', 'event_participants', 'event_announcements'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
  end loop;
end $$;

grant select,
  insert (id, organizer_id, trail_id, name, starts_at, difficulty, max_participants, description, requirements),
  update (name, starts_at, difficulty, max_participants, description, requirements, status)
  on public.hiking_events to authenticated;
create policy events_read on public.hiking_events for select to authenticated using (
  (status <> 'removed' and exists (select 1 from public.trails tr where tr.id = trail_id))
  or (select auth.uid()) = organizer_id or (select public.is_admin()));
create policy events_organizer_insert on public.hiking_events for insert to authenticated
  with check ((select auth.uid()) = organizer_id and exists (select 1 from public.trails tr where tr.id = trail_id));
create policy events_organizer_update on public.hiking_events for update to authenticated
  using ((select auth.uid()) = organizer_id or (select public.is_admin()))
  with check ((select auth.uid()) = organizer_id or (select public.is_admin()));

grant select, delete, insert (event_id, user_id, status), update (status) on public.event_participants to authenticated;
create policy participants_read on public.event_participants for select to authenticated
  using (exists (select 1 from public.hiking_events e where e.id = event_id));
create policy participants_self_insert on public.event_participants for insert to authenticated
  with check ((select auth.uid()) = user_id and exists (select 1 from public.hiking_events e where e.id = event_id));
create policy participants_self_update on public.event_participants for update to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy participants_remove on public.event_participants for delete to authenticated
  using ((select auth.uid()) = user_id or public.is_event_organizer(event_id) or (select public.is_admin()));

grant select, delete, insert (id, event_id, author_id, body) on public.event_announcements to authenticated;
create policy announcements_read on public.event_announcements for select to authenticated using (
  public.is_event_organizer(event_id) or public.is_event_attendee(event_id) or (select public.is_admin()));
create policy announcements_organizer_insert on public.event_announcements for insert to authenticated
  with check ((select auth.uid()) = author_id and public.is_event_organizer(event_id));
create policy announcements_organizer_delete on public.event_announcements for delete to authenticated
  using (public.is_event_organizer(event_id) or (select public.is_admin()));

commit;
