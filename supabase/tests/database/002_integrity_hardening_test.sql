-- Run only on disposable local Supabase via supabase test db (or scripts/db/test_database.sh).
-- Covers the PR #3 review findings fixed in 20261130000100_integrity_hardening.sql.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(18);

-- Fictional identity, no password. Transaction rolls back.
insert into auth.users(id,email) values ('10000000-0000-4000-8000-0000000000a1','rhove-hardening@example.invalid');
insert into public.profiles(id,name,username) values ('10000000-0000-4000-8000-0000000000a1','Hardening','hardening_a');
insert into public.parks(id,name,area,published) values ('h-park','Synthetic park','Test',true);
insert into public.trails(id,park_id,name,city,published) values
 ('h-open','h-park','Published synthetic trail','Test',true),
 ('h-open-2','h-park','Second published synthetic trail','Test',true),
 ('h-hidden','h-park','Unpublished synthetic trail','Test',false);
insert into public.hike_sessions(id,user_id,trail_id,started_at,ended_at,status,updated_at) values
 ('20000000-0000-4000-8000-0000000000a1','10000000-0000-4000-8000-0000000000a1','h-open',
  '2026-11-01 09:00+00','2026-11-01 11:00+00','completed','2000-01-01+00');

select is((select updated_at from public.hike_sessions where id='20000000-0000-4000-8000-0000000000a1'),
  now(),'Insert sets updated_at server-side, ignoring the supplied value');

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-0000000000a1","role":"authenticated"}',true);

-- Finding 3: completed sessions and their points.
select lives_ok($q$insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m)
 values ('20000000-0000-4000-8000-0000000000a1',0,0,'2026-11-01 10:00+00',0,0,5)$q$,
 'In-window point accepted after completion (offline upload)');
select throws_ok($q$insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m)
 values ('20000000-0000-4000-8000-0000000000a1',1,0,'2026-11-01 11:00:01+00',0,0,5)$q$,
 '42501',null,'Point observed after the session ended rejected');
select throws_ok($q$insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m)
 values ('20000000-0000-4000-8000-0000000000a1',2,0,'2026-11-01 08:59:59+00',0,0,5)$q$,
 '42501',null,'Point observed before the session started rejected');
select throws_ok($q$update public.hike_sessions set status='active', ended_at=null
 where id='20000000-0000-4000-8000-0000000000a1'$q$,'23514',null,'Completed session cannot be reopened');
select throws_ok($q$update public.hike_sessions set ended_at='2026-11-01 12:00+00'
 where id='20000000-0000-4000-8000-0000000000a1'$q$,'23514',null,'Completed session end time is final');
select lives_ok($q$update public.hike_sessions set distance_m=1234
 where id='20000000-0000-4000-8000-0000000000a1'$q$,'Completed session metrics can still be recomputed');

-- Finding 4: updated_at.
select throws_ok($q$update public.hike_sessions set updated_at='2000-01-01+00'
 where id='20000000-0000-4000-8000-0000000000a1'$q$,'42501',null,'Client cannot set session updated_at');
select is((select updated_at from public.hike_sessions where id='20000000-0000-4000-8000-0000000000a1'),
  now(),'Update sets updated_at server-side');

-- Finding 5: references to unpublished or missing trails fail identically.
select throws_ok($q$insert into public.interested_trails(user_id,trail_id)
 values ('10000000-0000-4000-8000-0000000000a1','h-hidden')$q$,'42501',null,'Cannot save an unpublished trail');
select throws_ok($q$insert into public.interested_trails(user_id,trail_id)
 values ('10000000-0000-4000-8000-0000000000a1','no-such-trail')$q$,'42501',null,
 'Missing trail fails the same way as unpublished (no existence oracle)');
select throws_ok($q$insert into public.hike_sessions(id,user_id,trail_id,started_at,status)
 values ('20000000-0000-4000-8000-0000000000a2','10000000-0000-4000-8000-0000000000a1','h-hidden',now(),'active')$q$,
 '42501',null,'Cannot start a session on an unpublished trail');
select throws_ok($q$insert into public.hazard_reports(id,reporter_id,trail_id,category,latitude,longitude,observed_at)
 values ('30000000-0000-4000-8000-0000000000a1','10000000-0000-4000-8000-0000000000a1','h-hidden','surface',0,0,now())$q$,
 '42501',null,'Cannot report on an unpublished trail');
select lives_ok($q$insert into public.interested_trails(user_id,trail_id)
 values ('10000000-0000-4000-8000-0000000000a1','h-open')$q$,'Published trail can still be saved');

-- Finding 6: planned-hike positions.
select lives_ok($q$insert into public.planned_hikes(user_id,trail_id,position) values
 ('10000000-0000-4000-8000-0000000000a1','h-open',0),('10000000-0000-4000-8000-0000000000a1','h-open-2',1)$q$,
 'Plans saved with distinct positions');
select lives_ok($q$update public.planned_hikes set position = 1 - position
 where user_id='10000000-0000-4000-8000-0000000000a1'$q$,'Swapping positions in one statement is allowed');
select lives_ok($q$set constraints public.planned_hikes_position_unique immediate$q$,
 'Swapped order satisfies the uniqueness check');
-- After the swap h-open is at 1 and h-open-2 at 0; moving h-open-2 to 1 collides.
select throws_ok($q$update public.planned_hikes set position = 1
 where user_id='10000000-0000-4000-8000-0000000000a1' and trail_id='h-open-2'$q$,
 '23505',null,'Duplicate position rejected');

reset role;
select * from finish();
rollback;
