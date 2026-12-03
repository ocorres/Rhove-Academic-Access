-- Rhove functional release: trail ratings and written reviews (FR012/FR013, TC-F4-03..08).
begin;

-- One review per hiker per trail: a second quick "Post" fails on the unique key (TC-F4-08).
-- Rating is required (TC-F4-05); text is stored as plain text and capped at 500 characters (TC-F4-06/07).
-- Admin removal is a soft delete so reports and audit history keep their target.
create table public.trail_reviews (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  trail_id text not null references public.trails(id),
  rating smallint not null check (rating between 1 and 5),
  body text not null default '' check (char_length(body) <= 500),
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  deleted_at timestamptz,
  deleted_by uuid references public.profiles(id) on delete set null,
  unique (user_id, trail_id)
);
create index trail_reviews_trail_idx on public.trail_reviews (trail_id, created_at desc) where deleted_at is null;

-- Marks edits (TC-F4-04 "Edited") whenever the rating or text changes.
create function public.trail_reviews_mark_edited() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.rating is distinct from old.rating or new.body is distinct from old.body then
    new.edited_at := now();
  end if;
  return new;
end $$;
revoke all on function public.trail_reviews_mark_edited() from public, anon, authenticated;
create trigger trail_reviews_before_update before update on public.trail_reviews
  for each row execute function public.trail_reviews_mark_edited();

-- Recalculates the trail's average rating and review count (FR012) after any change.
create function public.refresh_trail_rating(p_trail text) returns void
language sql security definer set search_path = '' as $$
  update public.trails t
  set average_rating = s.avg_rating, review_count = s.n
  from (select round(avg(r.rating)::numeric, 2) as avg_rating, count(*)::integer as n
        from public.trail_reviews r where r.trail_id = p_trail and r.deleted_at is null) s
  where t.id = p_trail;
$$;
revoke all on function public.refresh_trail_rating(text) from public, anon, authenticated;

create function public.trail_reviews_after_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op in ('UPDATE', 'DELETE') then perform public.refresh_trail_rating(old.trail_id); end if;
  if tg_op in ('INSERT', 'UPDATE') then perform public.refresh_trail_rating(new.trail_id); end if;
  if tg_op = 'INSERT' then perform public.log_interaction(new.user_id, new.trail_id, 'rate'); end if;
  return coalesce(new, old);
end $$;
revoke all on function public.trail_reviews_after_change() from public, anon, authenticated;
create trigger trail_reviews_after_change after insert or update or delete on public.trail_reviews
  for each row execute function public.trail_reviews_after_change();

-- Reviews with the author's public username (TC-F4-03), newest first. Runs with the caller's rights.
create view public.trail_review_feed with (security_invoker = true) as
  select r.id, r.trail_id, r.user_id, pp.username, pp.display_name, pp.avatar_path,
         r.rating, r.body, r.created_at, r.edited_at, (r.edited_at is not null) as is_edited
  from public.trail_reviews r
  join public.public_profiles pp on pp.id = r.user_id
  where r.deleted_at is null;
revoke all on public.trail_review_feed from public, anon, authenticated;
grant select on public.trail_review_feed to authenticated;

alter table public.trail_reviews enable row level security;
revoke all on table public.trail_reviews from public, anon, authenticated;
grant select, delete, insert (id, user_id, trail_id, rating, body), update (rating, body) on public.trail_reviews to authenticated;

create policy reviews_read on public.trail_reviews for select to authenticated using (
  (deleted_at is null and exists (select 1 from public.trails tr where tr.id = trail_id))
  or (select auth.uid()) = user_id or (select public.is_admin()));
create policy reviews_owner_insert on public.trail_reviews for insert to authenticated
  with check ((select auth.uid()) = user_id and exists (select 1 from public.trails tr where tr.id = trail_id));
create policy reviews_owner_update on public.trail_reviews for update to authenticated
  using ((select auth.uid()) = user_id and deleted_at is null) with check ((select auth.uid()) = user_id);
create policy reviews_owner_delete on public.trail_reviews for delete to authenticated
  using ((select auth.uid()) = user_id);

commit;
