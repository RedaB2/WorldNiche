-- Disposable cluster only. The snapshots below use entirely synthetic accounts.
begin;
insert into auth.users(id,email,email_confirmed_at)
  select ('73000000-0000-4000-8000-00000000000'||i)::uuid,'connected'||i||'@example.invalid',now()
  from generate_series(1,4) i;
insert into auth.sessions(id,user_id)
  select ('83000000-0000-4000-8000-00000000000'||i)::uuid,('73000000-0000-4000-8000-00000000000'||i)::uuid
  from generate_series(1,4) i;

create function pg_temp.member(i integer) returns uuid language plpgsql as $$
declare u uuid:=('73000000-0000-4000-8000-00000000000'||i)::uuid;
begin
  perform set_config('request.jwt.claims',json_build_object('sub',u,'session_id','83000000-0000-4000-8000-00000000000'||i)::text,true);
  return u;
end $$;
create function pg_temp.pair(peer uuid) returns jsonb language sql as $$
  select p from jsonb_array_elements(public.friend_passports(auth.uid())->'passports') p where p->>'friend_id'=peer::text
$$;
create function pg_temp.visit(u uuid,country text) returns uuid language plpgsql as $$
declare id uuid:=gen_random_uuid();
begin
  perform public.sync_travel_visits(u,0,jsonb_build_array(jsonb_build_object(
    'id',id,'revision',0,'operation',gen_random_uuid(),'payload',jsonb_build_object(
      'id',id,'countryId',country,'year',2024,'month',2,'day',18,'createdAt',123,
      'memory','Private memory','city','Private city','styles',array['Art'],'rating',2,'budget',3))));
  return id;
end $$;

set local role anon;
do $$ begin
  assert not has_function_privilege('public.create_passport_invite(uuid)','execute');
  assert not has_function_privilege('public.connect_friend(uuid,text)','execute');
  assert not has_function_privilege('public.passport_link_preview(text)','execute');
end $$;
set local role authenticated;
do $$
declare a uuid; b uuid; c uuid; d uuid; token text; alternate text; first_visit uuid; repeated uuid; pair jsonb;
begin
  assert not has_function_privilege('wn_private.passport_summary(uuid)','execute');
  assert not has_function_privilege('public.create_passport_link(uuid,text[],text,text,text)','execute');
  a:=pg_temp.member(1);
  perform public.update_my_profile('Explorer','globe',false);
  first_visit:=pg_temp.visit(a,'JP');
  repeated:=pg_temp.visit(a,'JP');
  perform public.sync_journal(a,gen_random_uuid(),
    '[{"country_id":"MA","field":"explored","sequence":1,"first_explored_at":1700000000,"last_explored_at":1700000000},
      {"country_id":"FR","field":"saved","saved":true,"sequence":2},
      {"country_id":"BE","field":"note","note":"Private note","sequence":3}]');
  token:=public.create_passport_invite(a)->>'token';
  assert public.preview_invite(token)->>'status'='self';
  b:=pg_temp.member(2);
  perform public.update_my_profile('Explorer','sun',false);
  perform pg_temp.visit(b,'IT');
  begin perform public.create_passport_invite(a); assert false; exception when insufficient_privilege then null; end;
  begin perform public.connect_friend(a,token); assert false; exception when insufficient_privilege then null; end;
  assert public.preview_invite(token)->>'shares_passport'='true';
  assert pg_temp.pair(a) is null,'Preview disclosed travel';
  assert public.connect_friend(b,token)->>'status'='accepted';
  assert public.connect_friend(b,token)->>'status'='already_friends';
  pair:=pg_temp.pair(a);
  assert pair->'theirs'='{"countries":["JP"],"explored_count":1}'::jsonb,'Only a distinct stamp and count cross the boundary';
  assert pair->'mine'='{"countries":["IT"],"explored_count":0}'::jsonb;
  assert pair->'sent'='[]' and pair->'received'='[]';
  assert public.list_friends()->0 @> '{"country_ids":[],"share_exploration":false,"explored_count":0}'::jsonb;
  assert not exists(select from public.wn_journal where user_id=a);
  assert not exists(select from public.travel_visits where owner_id=a);
  assert not (public.export_my_data()::text like '%JP%'),'Friend trip in export';
  perform pg_temp.member(1);
  assert pg_temp.pair(b)->'theirs'=pair->'mine' and pg_temp.pair(b)->'mine'=pair->'theirs';
  assert public.get_my_profile()->>'share_exploration'='false','Preserve quiz and postcard preference';
  begin
    perform public.share_passport_visit(a,b,(pg_temp.pair(b)->>'version')::uuid,first_visit,'JP',2024);
    assert false,'Unexpected manual detail grant';
  exception when insufficient_privilege then null; end;
  perform pg_temp.visit(a,'AR');
  perform public.sync_travel_visits(a,3,jsonb_build_array(jsonb_build_object(
    'id',first_visit,'revision',0,'deleted',true,'operation',gen_random_uuid())));
  assert pg_temp.pair(b)->'mine'->'countries'='["AR","JP"]','Keep country until last visit is deleted';
  perform public.sync_travel_visits(a,4,jsonb_build_array(jsonb_build_object(
    'id',repeated,'revision',0,'deleted',true,'operation',gen_random_uuid())));
  perform pg_temp.member(2);
  assert pg_temp.pair(a)->'theirs'->'countries'='["AR"]','New visits and deletions follow sync';

  c:=pg_temp.member(3);
  perform public.update_my_profile('Explorer','wave',true);
  assert public.preview_invite(token)->>'status'='unavailable';
  assert public.connect_friend(c,token)->>'status'='unavailable';
  assert public.accept_invite(token)->>'status'='unavailable';
  assert pg_temp.pair(a) is null;
  alternate:=public.create_invite()->>'token';
  perform pg_temp.member(1);
  assert public.connect_friend(a,alternate)->>'status'='unavailable','Legacy link cannot authorize sharing';
  assert public.accept_invite(alternate)->>'status'='accepted';
  assert not (pg_temp.pair(c) ? 'theirs');
  alternate:=public.create_passport_invite(a)->>'token';
  perform pg_temp.member(3);
  assert public.connect_friend(c,alternate)->>'status'='already_friends';
  assert not (pg_temp.pair(a) ? 'theirs'),'An existing friend cannot upgrade a grant by replay';
  alternate:=public.create_passport_invite(c)->>'token';
  d:=pg_temp.member(4);
  perform public.update_my_profile('Explorer','sun',false);
  assert public.accept_invite(alternate)->>'status'='accepted';
  assert not (pg_temp.pair(c) ? 'mine'),'Legacy acceptance cannot create automatic sharing';

  perform pg_temp.member(1);
  perform public.remove_friend(b);
  assert pg_temp.pair(b) is null;
  alternate:=public.create_passport_invite(a)->>'token';
  perform pg_temp.member(2);
  assert pg_temp.pair(a) is null;
  assert public.connect_friend(b,token)->>'status'='unavailable','A consumed invitation cannot reconnect';
  assert public.connect_friend(b,alternate)->>'status'='accepted';
  perform public.block_user(a);
  assert pg_temp.pair(a) is null;
  perform pg_temp.member(1);
  assert pg_temp.pair(b) is null;
  alternate:=public.create_passport_invite(a)->>'token';
  perform public.revoke_invites();
  perform pg_temp.member(4);
  assert public.connect_friend(d,alternate)->>'status'='unavailable';
  alternate:=public.create_passport_invite(d)->>'token';
  perform pg_temp.member(1);
  assert public.connect_friend(a,alternate)->>'status'='accepted';
end $$;

reset role;
select public.moderate_user('73000000-0000-4000-8000-000000000004','restrict');
set local role authenticated;
do $$ begin
  assert pg_temp.pair('73000000-0000-4000-8000-000000000004') is null;
end $$;
reset role;
select public.moderate_user('73000000-0000-4000-8000-000000000004','restore');
set local role authenticated;
do $$ begin
  assert not (pg_temp.pair('73000000-0000-4000-8000-000000000004') ? 'theirs');
end $$;
rollback;
\echo 'PASS: two-sided Passport connection, privacy, live additions and deletions, older clients, replay, removal, block and moderation.'
