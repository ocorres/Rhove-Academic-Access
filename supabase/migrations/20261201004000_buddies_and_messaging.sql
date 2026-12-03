-- Rhove functional release: Roving Buddy preferences, matching and requests (FR017-FR020, TC-F6)
-- and conversations/messages between matched hikers (FR021/FR022, TC-F7).
begin;

-- ---------------------------------------------------------------------------
-- Buddy preferences (FR017). Opt-in: only discoverable hikers appear to others. The exact location
-- never leaves this table; matching returns only a distance band.
-- ---------------------------------------------------------------------------
create table public.buddy_preferences (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  discoverable boolean not null default false,
  preferred_difficulty text check (preferred_difficulty in ('easy', 'moderate', 'hard')),
  typical_distance_m double precision check (typical_distance_m > 0 and typical_distance_m <= 160934.4),
  pace text check (pace in ('relaxed', 'moderate', 'fast')),
  pet_preference text not null default 'no_preference' check (pet_preference in ('with_pets', 'no_pets', 'no_preference')),
  availability text[] not null default '{}' check (availability <@ array['weekday_morning', 'weekday_afternoon',
    'weekday_evening', 'weekend_morning', 'weekend_afternoon', 'weekend_evening']),
  latitude double precision check (latitude between -90 and 90),
  longitude double precision check (longitude between -180 and 180),
  radius_m double precision not null default 16093.44 check (radius_m > 0 and radius_m <= 160934.4),
  location extensions.geography(Point, 4326) generated always as
    (extensions.st_setsrid(extensions.st_makepoint(longitude, latitude), 4326)::extensions.geography) stored,
  updated_at timestamptz not null default now(),
  check ((latitude is null) = (longitude is null))
);
create trigger buddy_preferences_updated_at before update on public.buddy_preferences
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Buddy requests (FR020). At most one pending-or-accepted request per pair, in either direction:
-- simultaneous requests cannot create two connections (TC-F6-06) and existing buddies cannot be
-- re-requested (TC-F6-05). A request to someone who already asked you accepts theirs instead.
-- ---------------------------------------------------------------------------
create table public.buddy_requests (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.profiles(id) on delete cascade,
  receiver_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined', 'cancelled', 'removed')),
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  check (sender_id <> receiver_id)
);
create unique index buddy_requests_one_active_pair on public.buddy_requests
  (least(sender_id, receiver_id), greatest(sender_id, receiver_id)) where status in ('pending', 'accepted');
create index buddy_requests_receiver_idx on public.buddy_requests (receiver_id, status);
create index buddy_requests_sender_idx on public.buddy_requests (sender_id, status);

create function public.buddy_requests_before_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_reverse uuid;
begin
  if not exists (select 1 from public.buddy_preferences b where b.user_id = new.receiver_id and b.discoverable)
     or public.account_restriction(new.receiver_id) <> 'active' then
    raise exception 'This hiker is not accepting buddy requests.' using errcode = 'check_violation';
  end if;
  select r.id into v_reverse from public.buddy_requests r
  where r.sender_id = new.receiver_id and r.receiver_id = new.sender_id and r.status = 'pending'
  for update;
  if v_reverse is not null then
    update public.buddy_requests set status = 'accepted', responded_at = now() where id = v_reverse;
    return null;  -- mutual interest: the existing request becomes the connection
  end if;
  return new;
end $$;
revoke all on function public.buddy_requests_before_insert() from public, anon, authenticated;
create trigger buddy_requests_before_insert before insert on public.buddy_requests
  for each row execute function public.buddy_requests_before_insert();

-- Allowed transitions: receiver accepts/declines a pending request; sender cancels it;
-- either side can remove an accepted buddy.
create function public.buddy_requests_before_update() returns trigger
language plpgsql set search_path = '' as $$
declare v_me uuid := (select auth.uid());
begin
  if new.status = old.status then return new; end if;
  if v_me is not null and not (
       (old.status = 'pending' and new.status in ('accepted', 'declined') and v_me = old.receiver_id)
    or (old.status = 'pending' and new.status = 'cancelled' and v_me = old.sender_id)
    or (old.status = 'accepted' and new.status = 'removed' and v_me in (old.sender_id, old.receiver_id))) then
    raise exception 'That buddy request change is not allowed.' using errcode = 'check_violation';
  end if;
  new.responded_at := now();
  return new;
end $$;
revoke all on function public.buddy_requests_before_update() from public, anon, authenticated;
create trigger buddy_requests_before_update before update on public.buddy_requests
  for each row execute function public.buddy_requests_before_update();

-- ---------------------------------------------------------------------------
-- Conversations (FR021): created automatically when a match is accepted; one per pair.
-- ---------------------------------------------------------------------------
create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  user_low uuid not null references public.profiles(id) on delete cascade,
  user_high uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  last_message_at timestamptz,
  check (user_low < user_high),
  unique (user_low, user_high)
);
create index conversations_high_idx on public.conversations (user_high);

create function public.buddy_requests_after_accept() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'accepted' and (tg_op = 'INSERT' or old.status is distinct from 'accepted') then
    insert into public.conversations (user_low, user_high)
    values (least(new.sender_id, new.receiver_id), greatest(new.sender_id, new.receiver_id))
    on conflict (user_low, user_high) do nothing;
  end if;
  return new;
end $$;
revoke all on function public.buddy_requests_after_accept() from public, anon, authenticated;
create trigger buddy_requests_after_accept after insert or update of status on public.buddy_requests
  for each row execute function public.buddy_requests_after_accept();

create function public.are_buddies(p_a uuid, p_b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.buddy_requests r
                 where r.status = 'accepted'
                   and least(r.sender_id, r.receiver_id) = least(p_a, p_b)
                   and greatest(r.sender_id, r.receiver_id) = greatest(p_a, p_b));
$$;
revoke all on function public.are_buddies(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Messages (FR022). Text must contain a non-space character and at most 1,000 characters
-- (TC-F7-03/04/05). A client-generated id makes offline retries idempotent (TC-F7-06).
-- Only current buddies can send; the recipient can mark messages read.
-- ---------------------------------------------------------------------------
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000 and body ~ '[^[:space:]]'),
  client_message_id uuid,
  created_at timestamptz not null default now(),
  read_at timestamptz,
  deleted_at timestamptz,
  deleted_by uuid references public.profiles(id) on delete set null,
  unique (sender_id, client_message_id)
);
create index messages_conversation_idx on public.messages (conversation_id, created_at);

create function public.is_conversation_member(p_conversation uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.conversations c
                 where c.id = p_conversation and (select auth.uid()) in (c.user_low, c.user_high));
$$;
revoke all on function public.is_conversation_member(uuid) from public, anon;
grant execute on function public.is_conversation_member(uuid) to authenticated;  -- used by policies; answers only for the caller

create function public.can_send_message(p_conversation uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.conversations c
                 where c.id = p_conversation and (select auth.uid()) in (c.user_low, c.user_high)
                   and public.are_buddies(c.user_low, c.user_high));
$$;
revoke all on function public.can_send_message(uuid) from public, anon;
grant execute on function public.can_send_message(uuid) to authenticated;  -- used by policies; answers only for the caller

create function public.messages_after_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.conversations set last_message_at = new.created_at where id = new.conversation_id;
  return new;
end $$;
revoke all on function public.messages_after_insert() from public, anon, authenticated;
create trigger messages_after_insert after insert on public.messages
  for each row execute function public.messages_after_insert();

-- ---------------------------------------------------------------------------
-- Buddy matching (FR018): matchScore = locationMatch (25) + difficultyMatch (25) + paceMatch (20)
-- + petMatch (15) + trailInterestMatch (15). Returns the FR018/FR019 card fields; the caller must have
-- buddy preferences. Runs with owner rights to compare preferences, but returns only public fields.
-- ---------------------------------------------------------------------------
create function public.buddy_recommendations(p_limit integer default 20)
returns table (user_id uuid, username text, display_name text, avatar_path text, match_score integer,
               shared_interests text[], distance_band text, pace text, preferred_difficulty text,
               typical_distance_m double precision, relationship text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_me uuid := (select auth.uid());
begin
  if v_me is null then
    raise exception 'Sign in to find buddies.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.buddy_preferences b where b.user_id = v_me) then
    raise exception 'Set up your buddy preferences first.' using errcode = 'check_violation';
  end if;
  return query
  with me as (
    select b.*, coalesce(b.preferred_difficulty, up.difficulty) as difficulty
    from public.buddy_preferences b left join public.user_preferences up on up.user_id = b.user_id
    where b.user_id = v_me),
  my_trails as (
    select it.trail_id from public.interested_trails it where it.user_id = v_me
    union select s.trail_id from public.trail_swipes s where s.user_id = v_me and s.direction = 'like'),
  candidates as (
    select b.*, coalesce(b.preferred_difficulty, up.difficulty) as difficulty, pp.username as uname,
           pp.display_name as dname, pp.avatar_path as avatar,
           case when me.location is not null and b.location is not null
                then extensions.st_distance(me.location, b.location) end as meters,
           least(me.radius_m, b.radius_m) as shared_radius
    from public.buddy_preferences b
    join public.public_profiles pp on pp.id = b.user_id
    left join public.user_preferences up on up.user_id = b.user_id
    cross join me
    where b.discoverable and b.user_id <> v_me
      and public.account_restriction(b.user_id) = 'active'
      and not exists (select 1 from public.buddy_requests r
                      where r.status = 'accepted'
                        and least(r.sender_id, r.receiver_id) = least(v_me, b.user_id)
                        and greatest(r.sender_id, r.receiver_id) = greatest(v_me, b.user_id))),
  shared as (
    select c.user_id as uid, array_agg(t.name order by t.name) as names, count(*) as n
    from candidates c
    join (select it.user_id, it.trail_id from public.interested_trails it
          union select s.user_id, s.trail_id from public.trail_swipes s where s.direction = 'like') theirs
      on theirs.user_id = c.user_id
    join my_trails mt on mt.trail_id = theirs.trail_id
    join public.trails t on t.id = theirs.trail_id
    group by c.user_id),
  scored as (
    select c.*, coalesce(sh.n, 0) as shared_n, sh.names as shared_names,
           case when c.meters is null then 0 else 25 * greatest(0, 1 - c.meters / c.shared_radius) end as loc_pts,
           case when c.difficulty is null or me.difficulty is null then 0
                when c.difficulty = me.difficulty then 25
                when abs(array_position(array['easy', 'moderate', 'hard'], c.difficulty)
                       - array_position(array['easy', 'moderate', 'hard'], me.difficulty)) = 1 then 12
                else 0 end as diff_pts,
           case when c.pace is null or me.pace is null then 0
                when c.pace = me.pace then 20
                when abs(array_position(array['relaxed', 'moderate', 'fast'], c.pace)
                       - array_position(array['relaxed', 'moderate', 'fast'], me.pace)) = 1 then 10
                else 0 end as pace_pts,
           case when c.pet_preference = me.pet_preference then 15
                when 'no_preference' in (c.pet_preference, me.pet_preference) then 8
                else 0 end as pet_pts,
           me.difficulty as my_difficulty, me.pet_preference as my_pets, me.pace as my_pace,
           me.availability as my_availability
    from candidates c cross join me left join shared sh on sh.uid = c.user_id)
  select s.user_id, s.uname, s.dname, s.avatar,
         round(s.loc_pts + s.diff_pts + s.pace_pts + s.pet_pts + 15.0 * least(s.shared_n, 3) / 3)::integer,
         array_remove(array[
           case when s.diff_pts = 25 then initcap(s.difficulty) || ' trails' end,
           case when s.pet_preference = 'with_pets' and s.my_pets = 'with_pets' then 'Dog-friendly hiking' end,
           case when s.meters is not null and s.meters <= s.shared_radius
                then ceil(s.shared_radius / 1609.344)::integer || ' mile radius' end,
           case when s.pace_pts = 20 then initcap(s.pace) || ' pace' end,
           case when s.availability && s.my_availability then 'Similar availability' end,
           case when s.shared_n > 0 then 'Both like ' || s.shared_names[1] end], null),
         case when s.meters is null then null
              when s.meters < 8046.72 then 'Under 5 miles'
              when s.meters < 16093.44 then '5-10 miles'
              when s.meters < 40233.6 then '10-25 miles'
              else 'Over 25 miles' end,
         s.pace, s.difficulty, s.typical_distance_m,
         coalesce((select case when r.sender_id = v_me then 'request_sent' else 'request_received' end
                   from public.buddy_requests r
                   where r.status = 'pending'
                     and least(r.sender_id, r.receiver_id) = least(v_me, s.user_id)
                     and greatest(r.sender_id, r.receiver_id) = greatest(v_me, s.user_id)), 'none')
  from scored s
  order by 5 desc, s.uname
  limit greatest(1, least(coalesce(p_limit, 20), 100));
end $$;
revoke all on function public.buddy_recommendations(integer) from public, anon;
grant execute on function public.buddy_recommendations(integer) to authenticated;

-- The signed-in hiker's buddies ("My Buddies", TC-F6-03) with public profile fields.
create view public.my_buddies with (security_invoker = true) as
  select r.id as request_id,
         case when r.sender_id = (select auth.uid()) then r.receiver_id else r.sender_id end as buddy_id,
         pp.username, pp.display_name, pp.avatar_path, r.responded_at as buddies_since
  from public.buddy_requests r
  join public.public_profiles pp
    on pp.id = case when r.sender_id = (select auth.uid()) then r.receiver_id else r.sender_id end
  where r.status = 'accepted' and (select auth.uid()) in (r.sender_id, r.receiver_id);
revoke all on public.my_buddies from public, anon, authenticated;
grant select on public.my_buddies to authenticated;

-- ---------------------------------------------------------------------------
-- Grants and policies.
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['buddy_preferences', 'buddy_requests', 'conversations', 'messages'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
  end loop;
end $$;

grant select, delete, insert (user_id, discoverable, preferred_difficulty, typical_distance_m, pace, pet_preference,
  availability, latitude, longitude, radius_m),
  update (discoverable, preferred_difficulty, typical_distance_m, pace, pet_preference, availability,
  latitude, longitude, radius_m) on public.buddy_preferences to authenticated;
create policy buddy_prefs_owner_read on public.buddy_preferences for select to authenticated using ((select auth.uid()) = user_id);
create policy buddy_prefs_owner_insert on public.buddy_preferences for insert to authenticated with check ((select auth.uid()) = user_id);
create policy buddy_prefs_owner_update on public.buddy_preferences for update to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy buddy_prefs_owner_delete on public.buddy_preferences for delete to authenticated using ((select auth.uid()) = user_id);

grant select, insert (sender_id, receiver_id), update (status) on public.buddy_requests to authenticated;
create policy buddy_requests_party_read on public.buddy_requests for select to authenticated
  using ((select auth.uid()) in (sender_id, receiver_id));
create policy buddy_requests_sender_insert on public.buddy_requests for insert to authenticated
  with check ((select auth.uid()) = sender_id and status = 'pending');
create policy buddy_requests_party_update on public.buddy_requests for update to authenticated
  using ((select auth.uid()) in (sender_id, receiver_id)) with check ((select auth.uid()) in (sender_id, receiver_id));

grant select on public.conversations to authenticated;
create policy conversations_member_read on public.conversations for select to authenticated
  using ((select auth.uid()) in (user_low, user_high));

grant select, insert (id, conversation_id, sender_id, body, client_message_id), update (read_at) on public.messages to authenticated;
create policy messages_member_read on public.messages for select to authenticated using (
  (deleted_at is null and public.is_conversation_member(conversation_id)) or (select public.is_admin()));
create policy messages_sender_insert on public.messages for insert to authenticated
  with check ((select auth.uid()) = sender_id and public.can_send_message(conversation_id));
create policy messages_recipient_read_receipt on public.messages for update to authenticated
  using (public.is_conversation_member(conversation_id) and sender_id <> (select auth.uid()))
  with check (public.is_conversation_member(conversation_id) and sender_id <> (select auth.uid()));

-- Deliver new messages in real time where Supabase Realtime is installed (TC-F7-02).
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'alter publication supabase_realtime add table public.messages';
  end if;
end $$;

commit;
