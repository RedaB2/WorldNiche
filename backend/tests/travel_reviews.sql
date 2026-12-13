\set ON_ERROR_STOP on
begin;

-- Fresh confirmed synthetic accounts, isolated from earlier test data.
insert into auth.users(id,email,email_confirmed_at)
select ('51000000-0000-4000-8000-00000000000'||i)::uuid,'review'||i||'@example.invalid',now()
  from generate_series(1,5) i;
insert into auth.sessions(id,user_id)
select ('61000000-0000-4000-8000-00000000000'||i)::uuid,('51000000-0000-4000-8000-00000000000'||i)::uuid
  from generate_series(1,5) i;
create function pg_temp.traveler(i integer) returns uuid language plpgsql as $$
declare u uuid:=('51000000-0000-4000-8000-00000000000'||i)::uuid;
begin
  perform set_config('request.jwt.claims',json_build_object('sub',u,'session_id','61000000-0000-4000-8000-00000000000'||i)::text,true);
  return u;
end $$;

set local role anon;
do $$ begin
  begin perform public.country_reviews(null,'MA'); raise exception 'Anonymous feed exposed'; exception when insufficient_privilege then null; end;
  begin perform public.review_signals(null); raise exception 'Anonymous signals exposed'; exception when insufficient_privilege then null; end;
end $$;

set local role authenticated;
do $$
declare a uuid:=pg_temp.traveler(1); b uuid; trip uuid:=gen_random_uuid(); rev uuid; result jsonb;
  y int:=extract(year from now() at time zone 'UTC');
begin
  for i in 1..5 loop
    perform pg_temp.traveler(i);
    perform public.update_my_profile('Explorer','globe',false);
  end loop;
  perform pg_temp.traveler(1);
  assert public.country_reviews(a,'MA')->>'count'='0';
  begin perform public.publish_country_review(a,'MA',trip,null,5,'family','food',2,null,null);
    raise exception 'Exploration accepted without travel'; exception when insufficient_privilege then null; end;
  perform public.sync_travel_visits(a,0,jsonb_build_array(jsonb_build_object(
    'id',trip,'revision',0,'operation',gen_random_uuid(),'payload',jsonb_build_object(
    'id',trip,'countryId','MA','year',y,'createdAt',123,'city','Private city','memory','Private memory','styles','["Private style"]'::jsonb))));
  begin perform public.publish_country_review(a,'IT',trip,null,5,'family','food',2,null,null);
    raise exception 'Wrong country accepted'; exception when insufficient_privilege then null; end;
  begin perform public.publish_country_review(a,'MA',trip,null,5,'family','food',2,y-3,null);
    raise exception 'False year accepted'; exception when insufficient_privilege then null; end;
  begin perform public.publish_country_review(a,'MA',trip,null,0,'family','food',2,null,null);
    raise exception 'Invalid rating accepted'; exception when check_violation then null; end;
  begin perform public.publish_country_review(a,'MA',trip,null,4,'free text','food',2,null,null);
    raise exception 'Unmoderated text accepted'; exception when check_violation then null; end;
  begin perform public.publish_country_review(a,'MA',trip,null,4,'solo','art',2,null,'https://example.invalid/');
    raise exception 'Link accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.publish_country_review(a,'MA',trip,null,4,'solo','art',2,null,repeat('a',501));
    raise exception 'Oversize tip accepted'; exception when invalid_parameter_value then null; end;
  perform public.publish_country_review(a,'MA',trip,null,4,'solo','art',2,y,'Take a sketchbook.');
  result:=public.country_reviews(a,'MA');
  assert result->>'count'='1' and result->'mine'->>'tip_status'='pending';
  assert result->'mine'->>'visit_id'=trip::text and result->'mine'->>'tip'='Take a sketchbook.';
  rev:=(result->'mine'->>'id')::uuid;
  begin perform public.publish_country_review(a,'MA',trip,null,1,'solo','art',2,null,'Duplicate');
    raise exception 'Duplicate accepted'; exception when sqlstate 'PT409' then null; end;
  begin perform public.review_action(a,rev,'report','other'); raise exception 'Self-report accepted'; exception when insufficient_privilege then null; end;
  begin perform wn_private.moderate_travel_review(rev,'approve_tip'); raise exception 'Self-approval allowed'; exception when insufficient_privilege then null; end;
  begin perform 1 from wn_private.travel_review_queue; raise exception 'Queue exposed'; exception when insufficient_privilege then null; end;
  begin perform 1 from wn_private.travel_reviews; raise exception 'Base table exposed'; exception when insufficient_privilege then null; end;
  begin perform 1 from wn_private.travel_review_blocks; raise exception 'Review blocks exposed'; exception when insufficient_privilege then null; end;
  begin perform 1 from wn_private.visible_reviews(a,null); raise exception 'Helper exposed'; exception when insufficient_privilege then null; end;
  assert public.export_my_data()->'travel_reviews' @> '[{"tip":"Take a sketchbook."}]';
  assert not (public.get_my_profile()->>'share_exploration')::boolean;
  b:=pg_temp.traveler(2);
  begin perform public.country_reviews(a,'MA'); raise exception 'Forged owner accepted'; exception when insufficient_privilege then null; end;
  begin perform public.review_action(b,rev,'delete',null); raise exception 'Foreign deletion accepted'; exception when insufficient_privilege then null; end;
  begin perform public.publish_country_review(b,'MA',trip,null,5,'solo','music',1,y,'Other');
    raise exception 'Someone else’s visit accepted'; exception when insufficient_privilege then null; end;
  result:=public.country_reviews(b,'MA');
  assert (result->>'rating')::numeric=4 and result->'reviews'->0->>'tip' is null;
  assert not (result->'reviews'->0 ?| array['visit_id','owner_id','tip_status','memory','city','styles']);
  assert result::text not like '%Private%' and result::text not like '%sketchbook%' and result::text not like '%'||a::text||'%';
  assert public.review_signals(b)='{}'::jsonb;
  perform set_config('test.review',rev::text,true);
  perform set_config('test.trip',trip::text,true);
end $$;

reset role;
do $$ begin assert exists(select from wn_private.travel_review_queue where tip='Take a sketchbook.'); end $$;
select wn_private.moderate_travel_review(current_setting('test.review')::uuid,'approve_tip');

set local role authenticated;
do $$
declare a uuid; b uuid:=pg_temp.traveler(2); rev uuid:=current_setting('test.review')::uuid;
  trip uuid:=current_setting('test.trip')::uuid; y int:=extract(year from now() at time zone 'UTC');
  entry jsonb; result jsonb; u uuid; id uuid;
begin
  entry:=public.country_reviews(b,'MA')->'reviews'->0;
  assert entry->>'tip'='Take a sketchbook.';
  perform public.review_action(b,rev,'report','misleading');
  perform public.review_action(b,rev,'report','misleading');
  assert public.country_reviews(b,'MA')->>'count'='0','Report hides review from reporter';
  assert jsonb_array_length(public.export_my_data()->'travel_review_reports')=1;
  a:=pg_temp.traveler(1);
  perform public.publish_country_review(a,'MA',trip,rev,5,'family','history',1,y,'Look for a walking tour.');
  begin perform public.publish_country_review(a,'MA',trip,rev,2,'solo','art',3,null,null);
    raise exception 'Stale edit accepted'; exception when sqlstate 'PT409' then null; end;
  begin perform public.review_action(a,rev,'delete',null);
    raise exception 'Stale deletion accepted'; exception when insufficient_privilege then null; end;
  rev:=(public.country_reviews(a,'MA')->'mine'->>'id')::uuid;
  perform set_config('test.new_review',rev::text,true);
  perform pg_temp.traveler(2);
  result:=public.country_reviews(b,'MA');
  assert result->>'count'='1' and result->'reviews'->0->>'tip' is null,'Edited tip requires fresh approval';
  for i in 3..4 loop
    u:=pg_temp.traveler(i);
    id:=gen_random_uuid();
    perform public.sync_travel_visits(u,0,jsonb_build_array(jsonb_build_object(
      'id',id,'revision',0,'operation',gen_random_uuid(),'payload',jsonb_build_object(
      'id',id,'countryId','MA','year',y,'createdAt',123,'city','','memory','','styles','[]'::jsonb))));
    perform public.publish_country_review(u,'MA',id,null,4,'friends','nature',2,y,null);
  end loop;
  perform pg_temp.traveler(2);
  result:=public.review_signals(b)->'MA';
  assert result->>'count'='3' and result->>'affordable'='1' and result->>'moderate'='2';
  assert (result->>'rating')::numeric between 4.33 and 4.34;
  perform pg_temp.traveler(1);
  assert public.review_signals(a)='{}'::jsonb,'Own review excluded';
end $$;

reset role;
do $$ begin
  begin perform wn_private.moderate_travel_review(current_setting('test.review')::uuid,'approve_tip');
    raise exception 'Stale approval accepted' using errcode='XX000'; exception when raise_exception then null; end;
  assert exists (select from wn_private.travel_review_queue where snapshot->>'tip'='Take a sketchbook.');
  perform wn_private.moderate_travel_review(current_setting('test.review')::uuid,'dismiss_reports');
  perform wn_private.moderate_travel_review(current_setting('test.new_review')::uuid,'reject_tip');
end $$;
update wn_private.travel_reviews set published_at=now()-interval '3 years' where owner_id='51000000-0000-4000-8000-000000000004';

set local role authenticated;
do $$
declare u uuid:=pg_temp.traveler(2); rev uuid:=current_setting('test.new_review')::uuid;
begin
  assert public.review_signals(u)='{}'::jsonb,'Old publications excluded';
  assert public.country_reviews(u,'MA')::text not like '%walking tour%';
  for i in 2..4 loop
    u:=pg_temp.traveler(i);
    perform public.review_action(u,rev,'report','abuse');
  end loop;
  u:=pg_temp.traveler(5);
  assert public.country_reviews(u,'MA')->>'count'='2','Reported revision hidden from others';
end $$;

reset role;
select wn_private.moderate_travel_review(current_setting('test.new_review')::uuid,'dismiss_reports');
set local role authenticated;
do $$
declare a uuid:=pg_temp.traveler(1); invite text:=public.create_invite()->>'token';
  e uuid:=pg_temp.traveler(5); rev uuid:=current_setting('test.new_review')::uuid; v uuid; data jsonb;
begin
  assert public.country_reviews(e,'MA')->>'count'='3';
  perform public.review_action(e,rev,'report_block','spam');
  assert public.country_reviews(e,'MA')->>'count'='2' and not exists(select from public.wn_blocks);
  begin perform wn_private.are_blocked(e,a); raise exception 'Private block lookup exposed';
    exception when insufficient_privilege then null; end;
  assert public.accept_invite(invite)->>'status'='unavailable';
  data:=public.export_my_data();
  assert jsonb_array_length(data->'travel_review_blocks')=1 and data->'blocks'='[]'::jsonb;
  assert data->'travel_review_reports' @> '[{"reason":"spam"}]' and data::text not like '%'||a::text||'%';
  begin perform public.report_user(a,'spam','Unavailable');
    raise exception 'Profile report accepted without a social relationship'; exception when insufficient_privilege then null; end;
  v:=pg_temp.traveler(3);
  assert public.accept_invite(invite)->>'status'='accepted';
  perform public.review_action(v,rev,'block',null);
  assert public.list_friends()='[]'::jsonb and public.accept_invite(invite)->>'status'='unavailable';
  assert public.export_my_data()::text not like '%'||a::text||'%';
  a:=pg_temp.traveler(1);
  assert public.list_friends()='[]'::jsonb and public.country_reviews(a,'MA')->>'count'='2';
  assert public.country_reviews(a,'MA')->'mine'->>'tip_status'='rejected';
  perform public.sync_travel_visits(a,1,jsonb_build_array(jsonb_build_object('id',current_setting('test.trip'),
    'operation',gen_random_uuid(),'revision',1,'deleted',true)));
  assert public.country_reviews(a,'MA')->>'mine' is null,'Visit deletion failed to remove review';
  begin perform public.publish_country_review(a,'MA',current_setting('test.trip')::uuid,null,3,'solo','food',null,null,null);
    raise exception 'Deleted visit reused'; exception when insufficient_privilege then null; end;
  v:=pg_temp.traveler(3);
  rev:=(public.country_reviews(v,'MA')->'mine'->>'id')::uuid;
  perform public.review_action(v,rev,'delete',null);
  assert public.country_reviews(v,'MA')->>'mine' is null and exists(select from public.travel_visits where owner_id=v);
end $$;

-- Existing social reports retain the sender's details and status in the export.
do $$ declare u uuid:=pg_temp.traveler(2); invite text:=public.create_invite()->>'token'; data jsonb;
begin
  perform pg_temp.traveler(5);
  assert public.accept_invite(invite)->>'status'='accepted';
  perform public.block_user(u);
  perform public.report_user(u,'spam','My report');
  data:=public.export_my_data();
  assert data->'blocks'->0->>'blocked'=u::text;
  assert data->'reports' @> '[{"reason":"spam","details":"My report","status":"open"}]';
  assert not (data->'reports'->0 ?| array['subject_id','reported_display_name','reported_avatar_path']);
end $$;

reset role;
select wn_private.moderate_user('51000000-0000-4000-8000-000000000004','restrict');
set local role authenticated;
do $$
declare u uuid:=pg_temp.traveler(5); review jsonb;
begin
  assert public.country_reviews(u,'MA')->>'count'='0','Restricted profile visible';
  u:=pg_temp.traveler(4);
  review:=public.country_reviews(u,'MA')->'mine';
  begin perform public.publish_country_review(u,'MA',(review->>'visit_id')::uuid,(review->>'id')::uuid,2,'solo','music',null,null,null);
    raise exception 'Restricted edit accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select wn_private.moderate_user('51000000-0000-4000-8000-000000000004','restore');
insert into wn_private.rate_events(user_id,action) select '51000000-0000-4000-8000-000000000004','publish_review_hour' from generate_series(1,12);
set local role authenticated;
do $$
declare u uuid:=pg_temp.traveler(4); review jsonb:=public.country_reviews(u,'MA')->'mine';
begin
  begin perform public.publish_country_review(u,'MA',(review->>'visit_id')::uuid,(review->>'id')::uuid,2,'solo','music',null,null,null);
    raise exception 'Review quota bypassed'; exception when sqlstate 'PT429' then null; end;
  perform public.authorize_deletion();
  begin perform public.country_reviews(u,'MA'); raise exception 'Quarantined profile can read'; exception when insufficient_privilege then null; end;
  u:=pg_temp.traveler(5);
  assert public.country_reviews(u,'MA')->>'count'='0';
end $$;
reset role;
delete from auth.users where id in ('51000000-0000-4000-8000-000000000004','51000000-0000-4000-8000-000000000001');
do $$ begin
  assert not exists(select from wn_private.travel_reviews);
  assert not exists(select from wn_private.travel_review_reports);
  assert not exists(select from wn_private.travel_review_blocks);
end $$;
rollback;
\echo 'PASS: travel review ownership, publication, reports, blocks, moderation, aggregates, limits, export and deletion.'
