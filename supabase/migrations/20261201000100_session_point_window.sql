-- Keep the session window and its recorded points consistent in either upload order.
-- The composite foreign key also serializes competing inserts and session closes.
begin;

alter table public.hike_sessions
  add column recording_window tstzrange generated always as
    (tstzrange(started_at, ended_at, '[]')) stored,
  add constraint hike_sessions_id_window_key unique (id, recording_window);

alter table public.gps_points add column recording_window tstzrange;
update public.gps_points p
set recording_window = s.recording_window
from public.hike_sessions s where s.id = p.session_id;

-- Validation deliberately fails the migration atomically if legacy points conflict.
alter table public.gps_points
  alter column recording_window set not null,
  add constraint gps_point_inside_session check (recording_window @> observed_at),
  add constraint gps_point_session_window foreign key (session_id, recording_window)
    references public.hike_sessions(id, recording_window)
    on update cascade on delete cascade;

create function public.copy_gps_recording_window() returns trigger
language plpgsql set search_path = '' as $$
begin
  select s.recording_window into new.recording_window
  from public.hike_sessions s where s.id = new.session_id;
  return new;
end $$;

revoke all on function public.copy_gps_recording_window() from public, anon, authenticated;
create trigger gps_points_copy_window before insert on public.gps_points
  for each row execute function public.copy_gps_recording_window();

commit;
