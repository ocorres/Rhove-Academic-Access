-- Rhove functional release: trail details, search, swipe feed, activity log, recommendations and user media.
-- Covers FR005-FR011 and test cases TC-F2 (search/filters/details) and TC-F3 (swipe feed).
begin;

-- ---------------------------------------------------------------------------
-- Trail details (FR007, TC-F2-04): pet rules, best time, congestion, review statistics.
-- Statistics are maintained by the reviews migration; clients only read them.
-- ---------------------------------------------------------------------------
alter table public.trails
  add column pet_rules text check (pet_rules is null or length(pet_rules) <= 200),
  add column best_time_to_visit text check (best_time_to_visit is null or length(best_time_to_visit) <= 200),
  add column congestion_level text check (congestion_level in ('low', 'moderate', 'high')),
  add column average_rating numeric(3, 2) check (average_rating between 1 and 5),
  add column review_count integer not null default 0 check (review_count >= 0);

-- ---------------------------------------------------------------------------
-- Activity log (FR008): view, like, save, rate, complete. Post id is optional for trail-level events.
-- ---------------------------------------------------------------------------
alter table public.user_interactions
  alter column id set default gen_random_uuid(),
  alter column occurred_at set default now(),
  alter column post_id drop not null,
  drop constraint user_interactions_action_check,
  add constraint user_interactions_action_check
    check (action in ('like', 'pass', 'skip', 'view', 'save', 'unsave', 'rate', 'complete', 'undo'));
create index user_interactions_trail_idx on public.user_interactions (trail_id, action);

create function public.log_interaction(p_user uuid, p_trail text, p_action text, p_post text default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.user_interactions (user_id, trail_id, post_id, action) values (p_user, p_trail, p_post, p_action);
$$;
revoke all on function public.log_interaction(uuid, text, text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Swipe feed (FR010, TC-F3): one current decision per user and trail. Undo deletes it (TC-F3-04);
-- offline replays upsert the same key (TC-F3-06); liked trails are direction = 'like'.
-- ---------------------------------------------------------------------------
create table public.trail_swipes (
  user_id uuid not null references public.profiles(id) on delete cascade,
  trail_id text not null references public.trails(id),
  direction text not null check (direction in ('like', 'dismiss')),
  swiped_at timestamptz not null default now(),
  primary key (user_id, trail_id)
);
create index trail_swipes_user_direction_idx on public.trail_swipes (user_id, direction, swiped_at desc);

create function public.trail_swipes_log() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    perform public.log_interaction(old.user_id, old.trail_id, 'undo');
    return old;
  end if;
  if tg_op = 'INSERT' or new.direction is distinct from old.direction then
    perform public.log_interaction(new.user_id, new.trail_id, case new.direction when 'like' then 'like' else 'pass' end);
  end if;
  return new;
end $$;
revoke all on function public.trail_swipes_log() from public, anon, authenticated;
create trigger trail_swipes_after_change after insert or update or delete on public.trail_swipes
  for each row execute function public.trail_swipes_log();

-- Saving (FR011) reuses interested_trails (user_id, trail_id, added_at) and is logged as activity.
create function public.interested_trails_log() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    perform public.log_interaction(old.user_id, old.trail_id, 'unsave');
    return old;
  end if;
  perform public.log_interaction(new.user_id, new.trail_id, 'save');
  return new;
end $$;
revoke all on function public.interested_trails_log() from public, anon, authenticated;
create trigger interested_trails_after_change after insert or delete on public.interested_trails
  for each row execute function public.interested_trails_log();

-- Completing a hike counts as completing the trail (FR008).
create function public.hike_sessions_log_completion() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'completed' and (tg_op = 'INSERT' or old.status is distinct from 'completed') then
    perform public.log_interaction(new.user_id, new.trail_id, 'complete');
  end if;
  return new;
end $$;
revoke all on function public.hike_sessions_log_completion() from public, anon, authenticated;
create trigger hike_sessions_after_completion after insert or update of status on public.hike_sessions
  for each row execute function public.hike_sessions_log_completion();

-- ---------------------------------------------------------------------------
-- Search (FR005/FR006, TC-F2-01..09). Runs with the caller's rights, so only published trails appear.
-- The query is trimmed, inner whitespace collapsed, capped at 100 characters, and LIKE wildcards escaped.
-- ---------------------------------------------------------------------------
create function public.search_trails(
  p_query text default null,
  p_difficulty text default null,
  p_max_distance_m double precision default null,
  p_max_ascent_m double precision default null,
  p_dogs_allowed boolean default null,
  p_accessible boolean default null,
  p_min_rating numeric default null,
  p_near_latitude double precision default null,
  p_near_longitude double precision default null,
  p_radius_m double precision default null,
  p_limit integer default 50)
returns table (
  trail_id text, name text, city text, park_name text, difficulty text,
  distance_m double precision, ascent_m double precision, dogs_allowed boolean, accessible boolean,
  pet_rules text, parking text, rating numeric, review_count integer, distance_from_point_m double precision)
language sql stable security invoker set search_path = '' as $$
  with q as (
    select nullif(left(regexp_replace(btrim(coalesce(p_query, '')), '\s+', ' ', 'g'), 100), '') as term,
           case when p_near_latitude is not null and p_near_longitude is not null then
             extensions.st_setsrid(extensions.st_makepoint(p_near_longitude, p_near_latitude), 4326)::extensions.geography
           end as point),
  candidates as (
    select t.*, pk.name as park, q.term, q.point,
           lower(t.name) as lname,
           replace(replace(replace(lower(coalesce(q.term, '')), '\', '\\'), '%', '\%'), '_', '\_') as pattern
    from public.trails t join public.parks pk on pk.id = t.park_id, q)
  select c.id, c.name, c.city, c.park, c.difficulty, c.distance_m, c.ascent_m, c.dogs_allowed, c.accessible,
         c.pet_rules, c.parking, coalesce(c.average_rating, c.rating::numeric(3, 2)), c.review_count,
         case when c.point is not null and c.trailhead is not null then extensions.st_distance(c.trailhead, c.point) end
  from candidates c
  where (c.term is null or lower(c.name || ' ' || c.city || ' ' || c.park) like '%' || c.pattern || '%' escape '\')
    and (p_difficulty is null or c.difficulty = lower(p_difficulty))
    and (p_max_distance_m is null or c.distance_m <= p_max_distance_m)
    and (p_max_ascent_m is null or c.ascent_m <= p_max_ascent_m)
    and (p_dogs_allowed is null or not p_dogs_allowed or c.dogs_allowed)
    and (p_accessible is null or not p_accessible or c.accessible)
    and (p_min_rating is null or coalesce(c.average_rating, c.rating) >= p_min_rating)
    and (c.point is null or p_radius_m is null or extensions.st_dwithin(c.trailhead, c.point, p_radius_m))
  order by
    case when c.term is null then 3
         when c.lname = lower(c.term) then 0
         when c.lname like c.pattern || '%' escape '\' then 1
         else 2 end,
    coalesce(c.average_rating, c.rating) desc nulls last, c.name
  limit greatest(1, least(coalesce(p_limit, 50), 200));
$$;
revoke all on function public.search_trails(text, text, double precision, double precision, boolean, boolean, numeric,
  double precision, double precision, double precision, integer) from public, anon;
grant execute on function public.search_trails(text, text, double precision, double precision, boolean, boolean, numeric,
  double precision, double precision, double precision, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- Recommendations (FR009/FR010, TC-F3-03/07). Score 0-100 from difficulty (25), distance (20),
-- location (20), pets (15) and community rating (20), adjusted by up to +/-15 from what the hiker has
-- liked or dismissed. Already-swiped trails are excluded, so the feed can run out (TC-F3-07).
-- ---------------------------------------------------------------------------
create function public.recommended_trails(p_limit integer default 20)
returns table (trail_id text, name text, city text, difficulty text, distance_m double precision,
               dogs_allowed boolean, rating numeric, match_score integer, reasons text[])
language sql stable security invoker set search_path = '' as $$
  with me as (
    select coalesce(up.difficulty, 'easy') as difficulty,
           coalesce(up.min_distance_m, 0) as min_m,
           coalesce(up.max_distance_m, 9656.064) as max_m,
           coalesce(up.hikes_with_pets or up.dog_friendly, false) as wants_pets,
           coalesce(up.area, '') as area,
           up.home_location, coalesce(up.search_radius_m, 40233.6) as radius_m
    from (select 1) one
    left join public.user_preferences up on up.user_id = (select auth.uid())),
  history as (
    select tr.difficulty, s.direction, count(*)::numeric as n
    from public.trail_swipes s join public.trails tr on tr.id = s.trail_id
    where s.user_id = (select auth.uid())
    group by tr.difficulty, s.direction),
  totals as (
    select coalesce(sum(n) filter (where direction = 'like'), 0) as likes,
           coalesce(sum(n) filter (where direction = 'dismiss'), 0) as dismisses
    from history),
  scored as (
    select t.id, t.name, t.city, t.difficulty, t.distance_m, t.dogs_allowed,
           coalesce(t.average_rating, t.rating::numeric(3, 2)) as rating,
           case
             when t.difficulty = me.difficulty then 25
             when t.difficulty is not null and abs(
               array_position(array['easy', 'moderate', 'hard'], t.difficulty) -
               array_position(array['easy', 'moderate', 'hard'], me.difficulty)) = 1 then 12
             else 0 end as difficulty_pts,
           case
             when t.distance_m is null then 10
             when t.distance_m between me.min_m and me.max_m then 20
             when t.distance_m < me.min_m then 20 * t.distance_m / me.min_m
             else 20 * greatest(0, 1 - (t.distance_m - me.max_m) / me.max_m) end as distance_pts,
           case
             when me.home_location is not null and t.trailhead is not null then
               20 * greatest(0, 1 - extensions.st_distance(t.trailhead, me.home_location) / me.radius_m)
             when me.area <> '' and (t.city ilike '%' || me.area || '%') then 20
             else 10 end as location_pts,
           case when not me.wants_pets then 15 when t.dogs_allowed then 15 else 0 end as pet_pts,
           20 * coalesce(t.average_rating, t.rating, 3) / 5 as rating_pts,
           case when totals.likes > 0
                then 15 * coalesce((select h.n from history h where h.difficulty = t.difficulty and h.direction = 'like'), 0) / totals.likes
                else 0 end
           - case when totals.dismisses > 0
                then 15 * coalesce((select h.n from history h where h.difficulty = t.difficulty and h.direction = 'dismiss'), 0) / totals.dismisses
                else 0 end as history_pts,
           me.difficulty as my_difficulty, me.wants_pets
    from public.trails t, me, totals
    where not exists (select 1 from public.trail_swipes s where s.user_id = (select auth.uid()) and s.trail_id = t.id))
  select s.id, s.name, s.city, s.difficulty, s.distance_m, s.dogs_allowed, s.rating,
         greatest(0, least(100, round(s.difficulty_pts + s.distance_pts + s.location_pts + s.pet_pts + s.rating_pts + s.history_pts)))::integer,
         array_remove(array[
           case when s.difficulty_pts = 25 then 'Matches your difficulty' end,
           case when s.distance_pts >= 20 then 'Within your distance range' end,
           case when s.location_pts >= 15 then 'Near your area' end,
           case when s.wants_pets and s.dogs_allowed then 'Pet-friendly' end,
           case when s.rating >= 4.5 then 'Highly rated' end,
           case when s.history_pts > 0 then 'Similar to trails you liked' end], null)
  from scored s
  order by 8 desc, s.rating desc nulls last, s.name
  limit greatest(1, least(coalesce(p_limit, 20), 100));
$$;
revoke all on function public.recommended_trails(integer) from public, anon;
grant execute on function public.recommended_trails(integer) to authenticated;

-- ---------------------------------------------------------------------------
-- Hiker photos/videos of trails (FR010 "photos/videos from other users"). Uploaded files live in the
-- private "trail-media" storage bucket under <user id>/...; rows are pending until an admin publishes them.
-- ---------------------------------------------------------------------------
create table public.trail_user_media (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  trail_id text not null references public.trails(id),
  kind text not null check (kind in ('photo', 'video')),
  object_path text not null unique check (length(object_path) between 3 and 300),
  caption text not null default '' check (char_length(caption) <= 300),
  moderation_status text not null default 'pending' check (moderation_status in ('pending', 'published', 'rejected')),
  created_at timestamptz not null default now(),
  check (split_part(object_path, '/', 1) = user_id::text)
);
create index trail_user_media_trail_idx on public.trail_user_media (trail_id, moderation_status, created_at desc);

-- ---------------------------------------------------------------------------
-- Grants and policies.
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['trail_swipes', 'trail_user_media'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
  end loop;
end $$;

grant select, delete, insert (user_id, trail_id, direction, swiped_at), update (direction, swiped_at)
  on public.trail_swipes to authenticated;
create policy swipes_owner_read on public.trail_swipes for select to authenticated using ((select auth.uid()) = user_id);
create policy swipes_owner_insert on public.trail_swipes for insert to authenticated with check ((select auth.uid()) = user_id);
create policy swipes_owner_update on public.trail_swipes for update to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy swipes_owner_delete on public.trail_swipes for delete to authenticated using ((select auth.uid()) = user_id);
create policy visible_trail_insert on public.trail_swipes as restrictive for insert to authenticated
  with check (exists (select 1 from public.trails tr where tr.id = trail_id));

grant select, delete, insert (id, user_id, trail_id, kind, object_path, caption), update (moderation_status)
  on public.trail_user_media to authenticated;
create policy media_read on public.trail_user_media for select to authenticated using (
  (select auth.uid()) = user_id or (select public.is_admin())
  or (moderation_status = 'published' and exists (select 1 from public.trails tr where tr.id = trail_id)));
create policy media_owner_insert on public.trail_user_media for insert to authenticated
  with check ((select auth.uid()) = user_id and moderation_status = 'pending'
              and exists (select 1 from public.trails tr where tr.id = trail_id));
create policy media_owner_delete on public.trail_user_media for delete to authenticated
  using ((select auth.uid()) = user_id or (select public.is_admin()));
create policy media_admin_update on public.trail_user_media for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

-- Storage bucket and object policies, only where Supabase Storage is installed (not on plain PostgreSQL CI).
do $$
begin
  if to_regclass('storage.buckets') is not null and to_regclass('storage.objects') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('trail-media', 'trail-media', false, 52428800,
            array['image/jpeg', 'image/png', 'image/heic', 'video/mp4', 'video/quicktime'])
    on conflict (id) do nothing;
    execute $p$create policy trail_media_owner_upload on storage.objects for insert to authenticated
      with check (bucket_id = 'trail-media' and (storage.foldername(name))[1] = (select auth.uid())::text)$p$;
    execute $p$create policy trail_media_owner_delete on storage.objects for delete to authenticated
      using (bucket_id = 'trail-media' and (storage.foldername(name))[1] = (select auth.uid())::text)$p$;
    execute $p$create policy trail_media_read on storage.objects for select to authenticated
      using (bucket_id = 'trail-media' and (
        (storage.foldername(name))[1] = (select auth.uid())::text
        or exists (select 1 from public.trail_user_media m where m.object_path = name)))$p$;
  end if;
end $$;

commit;
