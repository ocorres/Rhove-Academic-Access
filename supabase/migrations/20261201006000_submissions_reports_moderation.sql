-- Rhove functional release: trail submissions (FR027, TC-F9), reports (FR028/FR030, TC-F10)
-- and admin moderation (FR031-FR034, FR036, TC-F11).
begin;

-- ---------------------------------------------------------------------------
-- Trail submissions (FR027). Distance 0.1-50 miles (TC-F9-04); name required (TC-F9-02);
-- duplicates of a published trail or another open submission are rejected (TC-F9-03).
-- ---------------------------------------------------------------------------
create table public.trail_submissions (
  id uuid primary key default gen_random_uuid(),
  submitted_by uuid not null references public.profiles(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 120),
  location text not null check (length(btrim(location)) between 1 and 120),
  park_name text check (park_name is null or length(btrim(park_name)) between 1 and 120),
  description text not null default '' check (char_length(description) <= 2000),
  distance_m double precision not null check (distance_m between 160.9344 and 80467.2),
  difficulty text not null check (difficulty in ('easy', 'moderate', 'hard')),
  ascent_m double precision check (ascent_m >= 0 and ascent_m < 9000),
  dogs_allowed boolean,
  accessible boolean,
  parking text check (parking is null or length(parking) <= 200),
  latitude double precision check (latitude between -90 and 90),
  longitude double precision check (longitude between -180 and 180),
  status text not null default 'pending'
    check (status in ('pending', 'changes_requested', 'approved', 'rejected', 'withdrawn')),
  review_note text check (review_note is null or length(review_note) <= 1000),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  approved_trail_id text references public.trails(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((latitude is null) = (longitude is null))
);
create index trail_submissions_owner_idx on public.trail_submissions (submitted_by, created_at desc);
create index trail_submissions_pending_idx on public.trail_submissions (created_at) where status = 'pending';

create function public.normalize_place_text(p text) returns text
language sql immutable parallel safe set search_path = '' as $$
  select lower(regexp_replace(btrim(coalesce(p, '')), '\s+', ' ', 'g'));
$$;

create function public.trail_submissions_before_write() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_existing text;
begin
  if tg_op = 'UPDATE' and public.is_admin() then
    new.updated_at := now();
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.status not in ('pending', 'changes_requested') then
      raise exception 'This submission has already been reviewed.' using errcode = 'check_violation';
    end if;
    if new.status not in ('pending', 'withdrawn') then
      raise exception 'Only an admin can review a submission.' using errcode = '42501';
    end if;
    if new.status = 'pending' then new.review_note := old.review_note; end if;
    new.updated_at := now();
  end if;
  if new.status = 'pending' then
    select t.id into v_existing from public.trails t
    where t.published and public.normalize_place_text(t.name) = public.normalize_place_text(new.name)
      and (public.normalize_place_text(t.city) = public.normalize_place_text(new.location)
           or public.normalize_place_text(new.location) like split_part(public.normalize_place_text(t.city), ',', 1) || '%')
    limit 1;
    if v_existing is not null then
      raise exception 'This trail already exists.' using errcode = 'unique_violation',
        detail = 'existing_trail_id=' || v_existing;
    end if;
    if exists (select 1 from public.trail_submissions s
               where s.id <> new.id and s.status in ('pending', 'changes_requested')
                 and public.normalize_place_text(s.name) = public.normalize_place_text(new.name)
                 and public.normalize_place_text(s.location) = public.normalize_place_text(new.location)) then
      raise exception 'This trail has already been submitted and is awaiting review.' using errcode = 'unique_violation';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.trail_submissions_before_write() from public, anon, authenticated;
create trigger trail_submissions_before_write before insert or update on public.trail_submissions
  for each row execute function public.trail_submissions_before_write();

-- ---------------------------------------------------------------------------
-- Reports (FR028/FR030) about a user, review, message, event or trail. Reason is required
-- (TC-F10-04); nobody can report themselves or their own content (TC-F10-05); one open report per
-- reporter and target (TC-F10-06). The reported content's author is filled in automatically.
-- ---------------------------------------------------------------------------
create table public.content_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  target_type text not null check (target_type in ('user', 'review', 'message', 'event', 'trail')),
  target_user_id uuid references public.profiles(id) on delete cascade,
  target_review_id uuid references public.trail_reviews(id) on delete cascade,
  target_message_id uuid references public.messages(id) on delete cascade,
  target_event_id uuid references public.hiking_events(id) on delete cascade,
  target_trail_id text references public.trails(id) on delete cascade,
  reason text not null check (reason in ('spam', 'harassment', 'false_information', 'inappropriate_content',
                                         'safety_concern', 'other')),
  details text not null default '' check (char_length(details) <= 1000),
  status text not null default 'open' check (status in ('open', 'resolved', 'dismissed')),
  resolution text check (resolution is null or length(resolution) <= 1000),
  resolved_by uuid references public.profiles(id) on delete set null,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  target_key text generated always as (coalesce(target_review_id::text, target_message_id::text,
    target_event_id::text, target_trail_id, target_user_id::text)) stored,
  check (case target_type
    when 'user' then target_user_id is not null and num_nonnulls(target_review_id, target_message_id, target_event_id, target_trail_id) = 0
    when 'review' then target_review_id is not null and num_nonnulls(target_message_id, target_event_id, target_trail_id) = 0
    when 'message' then target_message_id is not null and num_nonnulls(target_review_id, target_event_id, target_trail_id) = 0
    when 'event' then target_event_id is not null and num_nonnulls(target_review_id, target_message_id, target_trail_id) = 0
    when 'trail' then target_trail_id is not null and num_nonnulls(target_review_id, target_message_id, target_event_id) = 0
  end),
  check (target_user_id is distinct from reporter_id)
);
create unique index content_reports_one_open_per_target on public.content_reports (reporter_id, target_type, target_key)
  where status = 'open';
create index content_reports_open_idx on public.content_reports (status, created_at);
create index content_reports_target_idx on public.content_reports (target_type, target_key);

alter table public.user_sanctions
  add constraint user_sanctions_report_fk foreign key (related_report_id)
    references public.content_reports(id) on delete set null;

create function public.content_reports_before_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.target_user_id := case new.target_type
    when 'user' then new.target_user_id
    when 'review' then (select r.user_id from public.trail_reviews r where r.id = new.target_review_id)
    when 'message' then (select m.sender_id from public.messages m where m.id = new.target_message_id)
    when 'event' then (select e.organizer_id from public.hiking_events e where e.id = new.target_event_id)
    else null end;
  if new.target_user_id = new.reporter_id then
    raise exception 'You cannot report yourself or your own content.' using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.content_reports c
             where c.reporter_id = new.reporter_id and c.status = 'open' and c.target_type = new.target_type
               and c.target_key = coalesce(new.target_review_id::text, new.target_message_id::text,
                                           new.target_event_id::text, new.target_trail_id, new.target_user_id::text)) then
    raise exception 'You already reported this %.', new.target_type using errcode = 'unique_violation';
  end if;
  return new;
end $$;
revoke all on function public.content_reports_before_insert() from public, anon, authenticated;
create trigger content_reports_before_insert before insert on public.content_reports
  for each row execute function public.content_reports_before_insert();

create function public.content_reports_after_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.write_audit('report.created', new.target_type, new.target_key,
    jsonb_build_object('report_id', new.id, 'reason', new.reason), new.reporter_id);
  return new;
end $$;
revoke all on function public.content_reports_after_insert() from public, anon, authenticated;
create trigger content_reports_after_insert after insert on public.content_reports
  for each row execute function public.content_reports_after_insert();

-- Admins read private messages only when a message has been reported. A function (not a subquery)
-- keeps the messages and reports policies from referring to each other recursively.
create function public.admin_can_read_message(p_message uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_admin() and exists (select 1 from public.content_reports c where c.target_message_id = p_message);
$$;
revoke all on function public.admin_can_read_message(uuid) from public, anon;
grant execute on function public.admin_can_read_message(uuid) to authenticated;  -- always false for non-admins

drop policy messages_member_read on public.messages;
create policy messages_member_read on public.messages for select to authenticated using (
  (deleted_at is null and public.is_conversation_member(conversation_id)) or public.admin_can_read_message(id));

-- ---------------------------------------------------------------------------
-- Admin moderation functions (FR031-FR034). Each checks admin rights, locks its target, and writes
-- the audit log (FR036). Errors use messages the app can show directly.
-- ---------------------------------------------------------------------------
create function public.require_admin() returns uuid
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then
    raise exception 'Access denied.' using errcode = '42501';
  end if;
  return (select auth.uid());
end $$;
revoke all on function public.require_admin() from public, anon, authenticated;

create function public.slugify(p text) returns text
language sql immutable parallel safe set search_path = '' as $$
  select trim(both '-' from regexp_replace(lower(coalesce(p, '')), '[^a-z0-9]+', '-', 'g'));
$$;

-- FR033: warn, suspend (with an end date), ban or restore. Bans also block sign-in in Supabase Auth.
create function public.admin_moderate_user(p_user uuid, p_action text, p_reason text,
                                           p_days integer default null, p_report uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_admin uuid := public.require_admin(); v_id uuid; v_kind text;
begin
  if p_user = v_admin then
    raise exception 'You cannot moderate your own account.' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.profiles p where p.id = p_user) then
    raise exception 'User not found.' using errcode = 'no_data_found';
  end if;
  v_kind := case p_action when 'warn' then 'warning' when 'suspend' then 'suspension'
                          when 'ban' then 'ban' when 'restore' then 'restore' end;
  if v_kind is null then
    raise exception 'Unknown moderation action: %', p_action using errcode = 'invalid_parameter_value';
  end if;
  if v_kind = 'suspension' and (p_days is null or p_days not between 1 and 365) then
    raise exception 'Choose a suspension length of 1 to 365 days.' using errcode = 'invalid_parameter_value';
  end if;
  insert into public.user_sanctions (user_id, kind, reason, ends_at, created_by, related_report_id)
  values (p_user, v_kind, coalesce(nullif(btrim(p_reason), ''), initcap(p_action)),
          case when v_kind = 'suspension' then now() + make_interval(days => p_days) end, v_admin, p_report)
  returning id into v_id;
  if v_kind in ('ban', 'restore') then
    execute 'update auth.users set banned_until = $1 where id = $2'
      using case when v_kind = 'ban' then 'infinity'::timestamptz end, p_user;
  end if;
  perform public.write_audit('user.' || v_kind, 'user', p_user::text,
    jsonb_build_object('reason', p_reason, 'days', p_days, 'report_id', p_report), v_admin);
  return v_id;
end $$;

-- FR034: remove content. Reviews and messages are soft-deleted; events marked removed; trails unpublished.
create function public.admin_remove_content(p_type text, p_id text, p_reason text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v_admin uuid := public.require_admin(); v_count integer;
begin
  case p_type
    when 'review' then
      update public.trail_reviews set deleted_at = now(), deleted_by = v_admin
      where id = p_id::uuid and deleted_at is null;
    when 'message' then
      update public.messages set deleted_at = now(), deleted_by = v_admin
      where id = p_id::uuid and deleted_at is null;
    when 'event' then
      update public.hiking_events set status = 'removed', removed_reason = p_reason
      where id = p_id::uuid and status <> 'removed';
    when 'trail' then
      update public.trails set published = false where id = p_id and published;
    when 'media' then
      update public.trail_user_media set moderation_status = 'rejected' where id = p_id::uuid;
    else
      raise exception 'Unknown content type: %', p_type using errcode = 'invalid_parameter_value';
  end case;
  get diagnostics v_count = row_count;
  if v_count = 0 then
    raise exception 'That content was already removed or does not exist.' using errcode = 'no_data_found';
  end if;
  perform public.write_audit('content.removed', p_type, p_id, jsonb_build_object('reason', p_reason), v_admin);
end $$;

-- FR031/FR033/FR034 via reports: dismiss, resolve, warn/suspend/ban the author, or delete the content.
-- A report that another admin already closed raises "This report was already resolved." (TC-F11-08).
create function public.admin_resolve_report(p_report uuid, p_action text, p_note text default null,
                                            p_days integer default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v_admin uuid := public.require_admin(); r public.content_reports;
begin
  select * into r from public.content_reports c where c.id = p_report for update;
  if not found then
    raise exception 'Report not found.' using errcode = 'no_data_found';
  end if;
  if r.status <> 'open' then
    raise exception 'This report was already resolved.' using errcode = 'check_violation';
  end if;
  if p_action in ('warn_user', 'suspend_user', 'ban_user') then
    if r.target_user_id is null then
      raise exception 'This report has no user to moderate.' using errcode = 'invalid_parameter_value';
    end if;
    perform public.admin_moderate_user(r.target_user_id, replace(p_action, '_user', ''),
      coalesce(p_note, 'Reported for ' || replace(r.reason, '_', ' ')), p_days, r.id);
  elsif p_action = 'delete_content' then
    if r.target_type = 'user' then
      raise exception 'Use warn, suspend or ban for user reports.' using errcode = 'invalid_parameter_value';
    end if;
    perform public.admin_remove_content(r.target_type, r.target_key, p_note);
  elsif p_action not in ('resolve', 'dismiss') then
    raise exception 'Unknown report action: %', p_action using errcode = 'invalid_parameter_value';
  end if;
  -- Close this report, and for deletions every other open report about the same content.
  update public.content_reports c
  set status = case when p_action = 'dismiss' then 'dismissed' else 'resolved' end,
      resolution = coalesce(p_note, p_action), resolved_by = v_admin, resolved_at = now()
  where c.id = r.id
     or (p_action = 'delete_content' and c.status = 'open' and c.target_type = r.target_type and c.target_key = r.target_key);
  perform public.write_audit('report.' || p_action, 'report', r.id::text,
    jsonb_build_object('target_type', r.target_type, 'target', r.target_key, 'note', p_note), v_admin);
end $$;

-- FR032: approve (publishes a new trail), reject (reason shown to the submitter), or request changes.
create function public.admin_review_trail_submission(p_submission uuid, p_decision text,
                                                     p_note text default null, p_park_id text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare v_admin uuid := public.require_admin(); s public.trail_submissions; v_park text; v_trail text;
begin
  select * into s from public.trail_submissions t where t.id = p_submission for update;
  if not found then
    raise exception 'Submission not found.' using errcode = 'no_data_found';
  end if;
  if s.status <> 'pending' then
    raise exception 'This submission was already reviewed.' using errcode = 'check_violation';
  end if;
  if p_decision in ('reject', 'request_changes') and nullif(btrim(p_note), '') is null then
    raise exception 'Enter a reason for the submitter.' using errcode = 'invalid_parameter_value';
  end if;
  if p_decision = 'approve' then
    v_park := p_park_id;
    if v_park is null then
      v_park := left(public.slugify(coalesce(s.park_name, s.location)), 60);
      insert into public.parks (id, name, area, published)
      values (v_park, coalesce(s.park_name, s.location), s.location, true)
      on conflict (id) do nothing;
    elsif not exists (select 1 from public.parks p where p.id = v_park) then
      raise exception 'Park not found.' using errcode = 'no_data_found';
    end if;
    v_trail := left(public.slugify(s.name), 50) || '-' || left(replace(s.id::text, '-', ''), 6);
    insert into public.trails (id, park_id, name, city, difficulty, distance_m, ascent_m, dogs_allowed, accessible,
                               summary, parking, latitude, longitude, published)
    values (v_trail, v_park, btrim(s.name), btrim(s.location), s.difficulty, s.distance_m, s.ascent_m, s.dogs_allowed,
            s.accessible, s.description, s.parking, s.latitude, s.longitude, true);
    update public.trail_submissions
    set status = 'approved', approved_trail_id = v_trail, review_note = p_note, reviewed_by = v_admin, reviewed_at = now()
    where id = s.id;
  elsif p_decision in ('reject', 'request_changes') then
    update public.trail_submissions
    set status = case p_decision when 'reject' then 'rejected' else 'changes_requested' end,
        review_note = btrim(p_note), reviewed_by = v_admin, reviewed_at = now()
    where id = s.id;
  else
    raise exception 'Unknown decision: %', p_decision using errcode = 'invalid_parameter_value';
  end if;
  perform public.write_audit('trail_submission.' || p_decision, 'trail_submission', s.id::text,
    jsonb_build_object('trail_id', v_trail, 'note', p_note), v_admin);
  return v_trail;
end $$;

-- Restore a removed trail or event, or publish user media (FR032/FR034 counterparts).
create function public.admin_restore_content(p_type text, p_id text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_admin uuid := public.require_admin();
begin
  case p_type
    when 'trail' then update public.trails set published = true where id = p_id;
    when 'media' then update public.trail_user_media set moderation_status = 'published' where id = p_id::uuid;
    when 'review' then update public.trail_reviews set deleted_at = null, deleted_by = null where id = p_id::uuid;
    else raise exception 'Unknown content type: %', p_type using errcode = 'invalid_parameter_value';
  end case;
  perform public.write_audit('content.restored', p_type, p_id, '{}', v_admin);
end $$;

-- FR031: user accounts with email and status for the admin dashboard.
create function public.admin_list_users(p_search text default null, p_limit integer default 50)
returns table (user_id uuid, username text, display_name text, email text, created_at timestamptz,
               status text, open_reports integer)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_admin();
  return query
  select p.id, p.username, p.name, u.email::text, p.created_at, public.account_restriction(p.id),
         (select count(*)::integer from public.content_reports c where c.target_user_id = p.id and c.status = 'open')
  from public.profiles p join auth.users u on u.id = p.id
  where p_search is null or p.username ilike '%' || btrim(p_search) || '%' or u.email ilike '%' || btrim(p_search) || '%'
  order by p.created_at desc
  limit greatest(1, least(coalesce(p_limit, 50), 500));
end $$;

-- FR031 dashboard tab counts.
create function public.admin_dashboard_counts()
returns table (pending_trail_submissions integer, open_user_reports integer, open_review_reports integer,
               open_message_reports integer, open_event_reports integer, open_trail_reports integer, pending_media integer)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_admin();
  return query select
    (select count(*)::integer from public.trail_submissions where status = 'pending'),
    (select count(*)::integer from public.content_reports where status = 'open' and target_type = 'user'),
    (select count(*)::integer from public.content_reports where status = 'open' and target_type = 'review'),
    (select count(*)::integer from public.content_reports where status = 'open' and target_type = 'message'),
    (select count(*)::integer from public.content_reports where status = 'open' and target_type = 'event'),
    (select count(*)::integer from public.content_reports where status = 'open' and target_type = 'trail'),
    (select count(*)::integer from public.trail_user_media where moderation_status = 'pending');
end $$;

do $$
declare f text;
begin
  foreach f in array array[
    'public.admin_moderate_user(uuid, text, text, integer, uuid)',
    'public.admin_remove_content(text, text, text)',
    'public.admin_resolve_report(uuid, text, text, integer)',
    'public.admin_review_trail_submission(uuid, text, text, text)',
    'public.admin_restore_content(text, text)',
    'public.admin_list_users(text, integer)',
    'public.admin_dashboard_counts()'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
revoke all on function public.normalize_place_text(text) from public, anon, authenticated;
revoke all on function public.slugify(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Grants and policies.
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['trail_submissions', 'content_reports'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
  end loop;
end $$;

grant select,
  insert (id, submitted_by, name, location, park_name, description, distance_m, difficulty, ascent_m, dogs_allowed,
          accessible, parking, latitude, longitude),
  update (name, location, park_name, description, distance_m, difficulty, ascent_m, dogs_allowed, accessible,
          parking, latitude, longitude, status)
  on public.trail_submissions to authenticated;
create policy submissions_read on public.trail_submissions for select to authenticated
  using ((select auth.uid()) = submitted_by or (select public.is_admin()));
create policy submissions_owner_insert on public.trail_submissions for insert to authenticated
  with check ((select auth.uid()) = submitted_by and status = 'pending');
create policy submissions_owner_update on public.trail_submissions for update to authenticated
  using ((select auth.uid()) = submitted_by) with check ((select auth.uid()) = submitted_by);

grant select,
  insert (id, reporter_id, target_type, target_user_id, target_review_id, target_message_id, target_event_id,
          target_trail_id, reason, details)
  on public.content_reports to authenticated;
create policy reports_read on public.content_reports for select to authenticated
  using ((select auth.uid()) = reporter_id or (select public.is_admin()));
-- The target must be visible to the reporter (e.g. only conversation members can report a message).
create policy reports_insert on public.content_reports for insert to authenticated with check (
  (select auth.uid()) = reporter_id and status = 'open' and case target_type
    when 'user' then exists (select 1 from public.public_profiles pp where pp.id = target_user_id)
    when 'review' then exists (select 1 from public.trail_reviews r where r.id = target_review_id)
    when 'message' then exists (select 1 from public.messages m where m.id = target_message_id)
    when 'event' then exists (select 1 from public.hiking_events e where e.id = target_event_id)
    when 'trail' then exists (select 1 from public.trails t where t.id = target_trail_id)
    else false end);

commit;
