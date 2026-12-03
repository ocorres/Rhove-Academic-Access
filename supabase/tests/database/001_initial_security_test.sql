-- Run only on disposable local Supabase via supabase test db.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, auth;
select plan(20);
-- Run independently of supabase/seed.sql: remove the local seed rows inside this rolled-back transaction.
delete from auth.users where email like '%@rovetest.com';
delete from public.trail_media where object_path like 'app-bundle/%';
delete from public.trails where id in ('alum', 'mission', 'rancho', 'peaks');

-- Fictional identities, no passwords. Transaction rolls back.
insert into auth.users(id,email) values
 ('10000000-0000-4000-8000-000000000001','rhove-test-a@example.invalid'),
 ('10000000-0000-4000-8000-000000000002','rhove-test-b@example.invalid');
insert into public.profiles(id,name,username) values
 ('10000000-0000-4000-8000-000000000001','Test A','test_a'),
 ('10000000-0000-4000-8000-000000000002','Test B','test_b');
insert into public.parks(id,name,area,published) values ('test-park','Synthetic park','Test',true);
insert into public.trails(id,park_id,name,city,published) values
 ('test-trail','test-park','Synthetic trail','Test',true),
 ('hidden-trail','test-park','Unpublished synthetic trail','Test',false);
insert into public.hike_sessions(id,user_id,trail_id,started_at,status) values
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','test-trail',now(),'active'),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','test-trail',now(),'active');
insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m)
 values ('20000000-0000-4000-8000-000000000002',0,0,now(),0,0,5);

select is((select count(*)::integer from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='public' and c.relrowsecurity and c.relname in
 ('profiles','user_preferences','parks','trails','trail_routes','trail_media','user_interactions',
 'interested_trails','planned_hikes','hike_sessions','gps_points','hazard_reports')),12,'All 12 tables have RLS');
select ok(not has_table_privilege('anon','public.trails','select'),'Anonymous catalog access denied');
select ok(not has_table_privilege('authenticated','public.trails','insert'),'Client catalog writes denied');
select ok(not has_column_privilege('authenticated','public.hazard_reports','moderation_status','insert'),'Clients cannot assign moderation');
select ok(not has_column_privilege('authenticated','public.hike_sessions','user_id','update'),'Session owner immutable to clients');

set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
select is((select count(*)::integer from public.profiles),1,'Owner sees own profile only');
select is((select count(*)::integer from public.trails),1,'Published catalog only');
select is((select count(*)::integer from public.hike_sessions),1,'Owner sees own session only');
select is((select count(*)::integer from public.gps_points),0,'Other account GPS invisible');
select lives_ok($q$insert into public.interested_trails(user_id,trail_id) values
 ('10000000-0000-4000-8000-000000000001','test-trail')$q$,'Save own trail');
select throws_ok($q$insert into public.interested_trails(user_id,trail_id) values
 ('10000000-0000-4000-8000-000000000002','test-trail')$q$,'42501',null,'Cannot save for another account');
select throws_ok($q$insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m)
 values ('20000000-0000-4000-8000-000000000002',1,0,now(),0,0,5)$q$,'42501',null,'Cannot insert into another account track');
select lives_ok($q$insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m)
 values ('20000000-0000-4000-8000-000000000001',0,0,now(),0,0,5)$q$,'Insert own point');
select throws_ok($q$insert into public.gps_points(session_id,sequence,segment,observed_at,latitude,longitude,horizontal_accuracy_m)
 values ('20000000-0000-4000-8000-000000000001',1,0,now(),91,0,5)$q$,'23514',null,'Invalid latitude rejected');
select throws_ok($q$update public.profiles set username='TEST_B' where id='10000000-0000-4000-8000-000000000001'$q$,'23505',null,'Case insensitive username uniqueness');
with changed as (update public.hike_sessions set distance_m=999 where id='20000000-0000-4000-8000-000000000002' returning id)
 select is((select count(*)::integer from changed),0,'Cross-account session update affects zero rows');
with removed as (delete from public.hike_sessions where id='20000000-0000-4000-8000-000000000002' returning id)
 select is((select count(*)::integer from removed),0,'Cross-account session delete affects zero rows');
select lives_ok($q$insert into public.hazard_reports(id,reporter_id,trail_id,category,latitude,longitude,observed_at,description)
 values ('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','test-trail','surface',0,0,now(),'Synthetic report')$q$,'Owner submits pending report');

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
select is((select count(*)::integer from public.hazard_reports),0,'Other account raw reports invisible');
select is((select count(*)::integer from public.gps_points),1,'Second account sees only its own point');
reset role;
select * from finish();
rollback;
