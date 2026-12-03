begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(6);

insert into auth.users(id,email) values ('d0000000-0000-4000-8000-000000000001','point-window@example.invalid');
insert into public.profiles(id,name,username) values ('d0000000-0000-4000-8000-000000000001','Window','window_test');
insert into public.parks(id,name,area,published) values ('window-park','Window park','Test',true);
insert into public.trails(id,park_id,name,city,published) values ('window-trail','window-park','Window trail','Test',true);
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"d0000000-0000-4000-8000-000000000001","role":"authenticated"}',true);

insert into public.hike_sessions(id,user_id,trail_id,started_at,status)
values ('d0000000-0000-4000-8000-000000000002','d0000000-0000-4000-8000-000000000001','window-trail','2026-12-01 09:00+00','active');
insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m) values ('d0000000-0000-4000-8000-000000000002',0,0,'2026-12-01 10:05+00',0,0,5);

select throws_ok($q$update public.hike_sessions set status='completed', ended_at='2026-12-01 10:00+00' where id='d0000000-0000-4000-8000-000000000002'$q$,'23514',null,'Cannot close before an existing GPS point');
select is((select status from public.hike_sessions where id='d0000000-0000-4000-8000-000000000002'), 'active', 'Rejected close leaves hike active');
select lives_ok($q$update public.hike_sessions set status='completed', ended_at='2026-12-01 10:05+00' where id='d0000000-0000-4000-8000-000000000002'$q$, 'Can close exactly at last observation');
select lives_ok($q$insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m) values ('d0000000-0000-4000-8000-000000000002',1,0,'2026-12-01 09:00+00',0,0,5)$q$, 'Offline upload at the start boundary succeeds');
select throws_ok($q$insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m) values ('d0000000-0000-4000-8000-000000000002',2,0,'2026-12-01 10:06+00',0,0,5)$q$, '42501',null,'Late upload outside closed window is rejected');
select is((select count(*) from public.gps_points where session_id='d0000000-0000-4000-8000-000000000002'),2::bigint,'Only valid observations persisted');
select * from finish();
rollback;
