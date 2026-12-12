-- All identities, trips and memories are synthetic and local.
\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,email_confirmed_at)
  select ('72000000-0000-4000-8000-00000000000'||i)::uuid,'stamp'||i||'@example.invalid',now()
  from generate_series(1,4) i;
insert into auth.sessions(id,user_id)
  select ('82000000-0000-4000-8000-00000000000'||i)::uuid,('72000000-0000-4000-8000-00000000000'||i)::uuid
  from generate_series(1,4) i;
create function pg_temp.traveler(i integer) returns uuid language plpgsql as $$
declare u uuid:=('72000000-0000-4000-8000-00000000000'||i)::uuid;
begin
  perform set_config('request.jwt.claims',json_build_object('sub',u,'session_id','82000000-0000-4000-8000-00000000000'||i)::text,true);
  return u;
end $$;
create function pg_temp.passport(peer uuid) returns jsonb language sql as $$
  select p from jsonb_array_elements(public.friend_passports(auth.uid())->'passports') p where p->>'friend_id'=peer::text
$$;
create function pg_temp.version(peer uuid) returns uuid language sql as $$
  select (pg_temp.passport(peer)->>'version')::uuid
$$;

set local role anon;
do $$ begin
  assert not has_function_privilege('public.supports_private_reading()', 'execute');
  assert not has_function_privilege('public.friend_passports(uuid,uuid)', 'execute');
  assert not has_function_privilege('public.share_passport_visit(uuid,uuid,uuid,uuid,text,integer,integer,text[])', 'execute');
  assert not has_function_privilege('public.revoke_passport_visit(uuid,uuid)', 'execute');
end $$;

set local role authenticated;
do $$
declare
  a uuid:=pg_temp.traveler(1); b uuid; c uuid; d uuid; link text;
  first_trip uuid:=gen_random_uuid(); again uuid:=gen_random_uuid(); undated uuid:=gen_random_uuid();
  trip jsonb; stamp jsonb; v uuid; other_version uuid; extracted text; invalid text;
begin
  assert public.supports_private_reading();
  assert not has_table_privilege('wn_private.passport_versions','select');
  assert not has_table_privilege('wn_private.passport_stamps','select,insert,update,delete');
  assert to_regprocedure('public.share_passport_visit(uuid,uuid,uuid,uuid,text,integer,integer,text[],text)') is null;
  assert not has_function_privilege('wn_private.export_before_passports()','execute');
  perform public.ensure_private_account();
  begin perform public.friend_passports(a); assert false,'No social profile';
    exception when insufficient_privilege then null; end;
  perform public.update_my_profile('Explorer','globe',true);
  perform public.sync_explorations(array['IT','EG']);
  perform public.sync_journal(a,gen_random_uuid(),
    '[{"country_id":"MA","field":"explored","sequence":1,"first_explored_at":1700000000,"last_explored_at":1700000000}]');
  assert (select count(*) from public.wn_explorations)=3,'Owner still has private history';
  trip:=jsonb_build_object('id',first_trip,'countryId','JP','year',2024,'month',4,'day',15,'createdAt',123,
    'city','Private city','memory','The last train.',
    'rating',5,'budget',1,'durationDays',7,'styles',array['Art','Music','Unchecked']);
  perform public.sync_travel_visits(a,0,jsonb_build_array(
    jsonb_build_object('id',first_trip,'revision',0,'operation',gen_random_uuid(),'payload',trip),
    jsonb_build_object('id',again,'revision',0,'operation',gen_random_uuid(),
      'payload',(trip-array['month','day'])||jsonb_build_object('id',again,'year',2025)),
    jsonb_build_object('id',undated,'revision',0,'operation',gen_random_uuid(),
      'payload',(trip-array['year','month','day'])||jsonb_build_object('id',undated,'countryId','FR'))));
  link:=public.create_invite()->>'token';
  b:=pg_temp.traveler(2);
  perform public.update_my_profile('Explorer','globe',false);
  perform public.accept_invite(link);
  assert public.list_friends()->0 @> '{"explored_count":0,"share_exploration":false,"country_ids":[]}'::jsonb;
  assert public.list_friends()->0->'country_ids'='[]' and not exists (select from public.wn_explorations);
  assert pg_temp.passport(a)->'received'='[]','Legacy opt-in gave a friend travel details';
  other_version:=pg_temp.version(a);
  c:=pg_temp.traveler(3);
  perform public.update_my_profile('Explorer','globe',true);
  perform public.accept_invite(link);
  d:=pg_temp.traveler(4);
  perform public.update_my_profile('Explorer','globe',true);
  assert public.friend_passports(d)='{"passports":[],"more":false}';
  begin perform public.friend_passports(a); assert false,'Read another account';
    exception when insufficient_privilege then null; end;
  perform pg_temp.traveler(1);
  assert pg_temp.passport(b)->'sent'='[]';
  v:=pg_temp.version(b);
  assert v<>other_version;
  begin perform public.share_passport_visit(a,d,v,first_trip,'JP'); assert false,'Stranger';
    exception when insufficient_privilege then null; end;
  begin perform public.share_passport_visit(b,a,other_version,first_trip,'JP'); assert false,'Forged sender';
    exception when insufficient_privilege then null; end;
  begin perform public.share_passport_visit(a,c,v,first_trip,'JP'); assert false,'Wrong friend version';
    exception when sqlstate 'PT409' then null; end;
  begin perform public.share_passport_visit(a,b,v,first_trip,'EG'); assert false,'Reading became a visit';
    exception when invalid_parameter_value then null; end;
  begin perform public.share_passport_visit(a,b,v,first_trip,'JP',2023); assert false,'False year';
    exception when invalid_parameter_value then null; end;
  begin perform public.share_passport_visit(a,b,v,first_trip,'JP',null,4); assert false,'Month without year';
    exception when invalid_parameter_value then null; end;
  begin perform public.share_passport_visit(a,b,v,again,'JP',2025,5); assert false,'Invented month';
    exception when invalid_parameter_value then null; end;
  begin perform public.share_passport_visit(a,b,v,undated,'FR',2024); assert false,'Invented date';
    exception when invalid_parameter_value then null; end;
  begin perform public.share_passport_visit(a,b,v,first_trip,'JP',null,null,'{Food}'); assert false,'Invented highlight';
    exception when invalid_parameter_value then null; end;
  begin perform public.share_passport_visit(a,b,v,first_trip,'JP',null,null,'{Unchecked}'); assert false,'Unvetted style';
    exception when invalid_parameter_value then null; end;
  foreach invalid in array array['','Private city','The last train.','Music and my note',repeat('x',241)] loop
    begin perform public.share_passport_visit(a,b,v,first_trip,'JP',null,null,array[invalid]);
      assert false,'Freeform content accepted'; exception when invalid_parameter_value then null; end;
  end loop;

  -- The legacy setting is independent. A stamp requires a new explicit grant.
  perform public.update_my_profile('Explorer','globe',false);
  perform public.share_passport_visit(a,b,v,first_trip,'JP',2024,4,'{Music}');
  assert pg_temp.version(b)<>v;
  begin perform public.share_passport_visit(a,b,v,again,'JP'); assert false,'Replay';
    exception when sqlstate 'PT409' then null; end;
  begin perform public.share_passport_visit(a,b,pg_temp.version(b),first_trip,'JP'); assert false,'Overwrite';
    exception when sqlstate 'PT409' then null; end;
  stamp:=pg_temp.passport(b)->'sent'->0;
  assert stamp=jsonb_build_object('id',stamp->>'id','visit_id',first_trip,'country_id','JP',
    'year',2024,'month',4,'styles',array['Music']);
  perform set_config('test.stamp',stamp->>'id',true);
  perform set_config('test.first_trip',first_trip::text,true);
  perform set_config('test.again',again::text,true);
  perform set_config('test.undated',undated::text,true);
  assert jsonb_array_length(public.export_my_data()->'sent_passport_stamps')=1;
  perform pg_temp.traveler(2);
  assert pg_temp.version(a)=other_version,'Incoming changes touched my write version';
  assert pg_temp.passport(a)->'received'->0 = jsonb_build_object('id',stamp->>'id','country_id','JP',
    'year',2024,'month',4,'styles',array['Music']),'Private values reached recipient';
  assert not exists(select from public.travel_visits);
  extracted:=public.export_my_data()::text;
  assert strpos(extracted,first_trip::text)=0 and strpos(extracted,'The last train')=0;
  begin perform public.share_passport_visit(b,a,other_version,first_trip,'JP'); assert false,'Shared a foreign visit';
    exception when invalid_parameter_value then null; end;
  begin perform public.revoke_passport_visit(b,(stamp->>'id')::uuid); assert false,'Revoked a foreign grant';
    exception when insufficient_privilege then null; end;
  perform pg_temp.traveler(3);
  assert pg_temp.passport(a)->'received'='[]','Shared with another accepted friend';

  perform pg_temp.traveler(1);
  perform public.share_passport_visit(a,b,pg_temp.version(b),again,'JP',2025,null,'{}');
  perform public.share_passport_visit(a,b,pg_temp.version(b),undated,'FR');
  perform public.sync_travel_visits(a,3,jsonb_build_array(jsonb_build_object(
    'id',first_trip,'revision',1,'operation',gen_random_uuid(),'payload',
    trip||'{"year":2022,"memory":"Private revision","styles":[]}'::jsonb)));
end $$;

-- Simulate two friends with a full set of grants. The page boundary must
-- preserve both the recipient's totals and every owner control for revocation.
savepoint paging;
reset role;
with trips as (
  insert into public.travel_visits(owner_id,id,revision,operation,deleted,country_id,payload)
    select v.recipient,gen_random_uuid(),i,gen_random_uuid(),false,'FR','{}'
    from wn_private.passport_versions v cross join generate_series(1,500) i
    where v.sender=auth.uid()
    returning owner_id,id,country_id
)
insert into wn_private.passport_stamps(sender,recipient,visit_id,country_id,styles)
  select owner_id,auth.uid(),id,country_id,'{}' from trips;
set local role authenticated;
do $$
declare page jsonb:=public.friend_passports(auth.uid()); cursor_id uuid;
begin
  assert page->>'more'='true' and jsonb_array_length(page->'passports')=1;
  assert jsonb_array_length(page->'passports'->0->'received')=500;
  assert jsonb_array_length(page->'passports'->0->'sent')=3;
  cursor_id:=(page->'passports'->0->>'friend_id')::uuid;
  page:=public.friend_passports(auth.uid(),cursor_id);
  assert page->>'more'='false' and jsonb_array_length(page->'passports')=1;
  assert jsonb_array_length(page->'passports'->0->'received')=500;
  assert (page->'passports'->0->>'friend_id')::uuid>cursor_id;
end $$;
rollback to paging;

do $$
declare
  a uuid:=pg_temp.traveler(1); b uuid:=pg_temp.traveler(2); c uuid;
  stamp uuid:=current_setting('test.stamp')::uuid; again uuid:=current_setting('test.again')::uuid;
  undated uuid:=current_setting('test.undated')::uuid; stamps jsonb; stale uuid; link text;
begin
  stamps:=pg_temp.passport(a)->'received';
  assert jsonb_array_length(stamps)=3 and (select count(distinct s->>'country_id') from jsonb_array_elements(stamps) s)=2;
  assert stamps @> '[{"country_id":"JP","year":2024,"month":4,"styles":["Music"]},
                     {"country_id":"JP","year":2025,"month":null},
                     {"country_id":"FR","year":null,"month":null}]';
  assert stamps::text !~ '(Private|Secret|status|visit_id|submission|submitted|day|rating|budget|created|city|duration|photos)';
  assert public.export_my_data()::text not like '%The last train%','Recipient export retained text';
  perform pg_temp.traveler(1);
  stale:=pg_temp.version(b);
  perform public.revoke_passport_visit(a,stamp);
  begin perform public.share_passport_visit(a,b,stale,current_setting('test.first_trip')::uuid,'JP'); assert false,'Post-revoke replay';
    exception when sqlstate 'PT409' then null; end;
  perform pg_temp.traveler(2);
  assert jsonb_array_length(pg_temp.passport(a)->'received')=2 and strpos(pg_temp.passport(a)::text,stamp::text)=0;
  c:=pg_temp.traveler(3);
  perform pg_temp.traveler(1);
  perform public.share_passport_visit(a,c,pg_temp.version(c),again,'JP',null,null);
  stale:=pg_temp.version(c);
  perform public.remove_friend(c);
  link:=public.create_invite()->>'token';
  perform pg_temp.traveler(3);
  perform public.accept_invite(link);
  assert pg_temp.passport(a)->'received'='[]','Reconnection restored old shares';
  perform pg_temp.traveler(1);
  begin perform public.share_passport_visit(a,c,stale,again,'JP'); assert false,'Pre-removal version';
    exception when sqlstate 'PT409' then null; end;
  perform public.share_passport_visit(a,c,pg_temp.version(c),again,'JP',null,null);
  perform pg_temp.traveler(3);
  assert pg_temp.passport(a)->'received'->0->>'year' is null,'Unselected known date escaped';
  perform pg_temp.traveler(1);
  perform public.sync_travel_visits(a,4,jsonb_build_array(jsonb_build_object(
    'id',undated,'revision',3,'operation',gen_random_uuid(),'deleted',true)));
  assert jsonb_array_length(pg_temp.passport(b)->'sent')=1,'Tombstone failed to revoke';
  begin perform public.share_passport_visit(a,b,pg_temp.version(b),undated,'FR'); assert false,'Deleted trip';
    exception when invalid_parameter_value then null; end;
  perform pg_temp.traveler(2);
  perform public.block_user(a);
  assert pg_temp.passport(a) is null;
  perform pg_temp.traveler(1);
  assert pg_temp.passport(b) is null and jsonb_array_length(pg_temp.passport(c)->'sent')=1;
  perform set_config('test.before_restrict',pg_temp.version(c)::text,true);
end $$;

set local role service_role;
do $$ begin
  perform wn_private.moderate_user('72000000-0000-4000-8000-000000000003','restrict');
end $$;
set local role authenticated;
do $$
declare c uuid:=pg_temp.traveler(3); a uuid;
begin
  begin perform public.friend_passports(c); assert false,'Restricted account';
    exception when insufficient_privilege then null; end;
  a:=pg_temp.traveler(1);
  assert pg_temp.passport(c) is null;
  begin perform public.share_passport_visit(a,c,current_setting('test.before_restrict')::uuid,current_setting('test.again')::uuid,'JP');
    assert false,'Shared with restricted account'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  assert not exists(select from wn_private.passport_stamps);
  perform wn_private.moderate_user('72000000-0000-4000-8000-000000000003','restore');
end $$;
set local role authenticated;
do $$
declare c uuid:=pg_temp.traveler(3); a uuid:=pg_temp.traveler(1);
begin
  assert pg_temp.passport(c)->'sent'='[]' and pg_temp.version(c)<>current_setting('test.before_restrict')::uuid;
  perform public.share_passport_visit(a,c,pg_temp.version(c),current_setting('test.again')::uuid,'JP');
  perform pg_temp.traveler(3);
  assert jsonb_array_length(pg_temp.passport(a)->'received')=1;
  perform public.authorize_deletion();
  perform pg_temp.traveler(1);
  assert pg_temp.passport(c) is null and public.export_my_data()->'sent_passport_stamps'='[]';
end $$;
reset role;
delete from auth.users where id='72000000-0000-4000-8000-000000000003';
delete from auth.sessions where user_id='72000000-0000-4000-8000-000000000001';
do $$ begin
  assert not exists(select from wn_private.passport_stamps);
  assert not exists(select from wn_private.passport_versions where sender='72000000-0000-4000-8000-000000000001');
end $$;
set local role authenticated;
do $$ begin
  assert not public.supports_private_reading();
  begin perform public.friend_passports(auth.uid()); assert false,'Revoked session';
    exception when invalid_authorization_specification then null; end;
end $$;
rollback;
\echo 'PASS: legacy privacy, visit-only grants, dates, repeated trips, restrictions, account boundaries, revocation and deletion.'
