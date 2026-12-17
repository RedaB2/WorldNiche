-- Disposable PostgreSQL only. No real sessions, visits or invitations.
begin;

insert into auth.users(id,email,email_confirmed_at)
  select ('74000000-0000-4000-8000-00000000000'||i)::uuid,'shelf'||i||'@example.invalid',now()
  from generate_series(1,4) i;
insert into auth.sessions(id,user_id)
  select ('84000000-0000-4000-8000-00000000000'||i)::uuid,('74000000-0000-4000-8000-00000000000'||i)::uuid
  from generate_series(1,4) i;

create function pg_temp.member(i integer) returns uuid language plpgsql as $$
declare u uuid:=('74000000-0000-4000-8000-00000000000'||i)::uuid;
begin
  perform set_config('request.jwt.claims',json_build_object(
    'sub',u,'session_id','84000000-0000-4000-8000-00000000000'||i)::text,true);
  return u;
end $$;

create function pg_temp.pair(peer uuid) returns jsonb language sql as $$
  select p from jsonb_array_elements(public.friend_passports(auth.uid())->'passports') p where p->>'friend_id'=peer::text
$$;

create function pg_temp.visit(country text) returns uuid language plpgsql as $$
declare id uuid:=gen_random_uuid();
begin
  perform public.sync_travel_visits(auth.uid(),0,jsonb_build_array(jsonb_build_object(
    'id',id,'revision',0,'operation',gen_random_uuid(),'payload',jsonb_build_object(
      'id',id,'countryId',country,'year',2024,'createdAt',123,'rating',4,
      'memory','Private memory','city','Private city','styles',array['Art']))));
  return id;
end $$;

create function pg_temp.remove_visit(id uuid) returns void language plpgsql as $$
begin
  perform public.sync_travel_visits(auth.uid(),0,jsonb_build_array(jsonb_build_object(
    'id',id,'revision',0,'operation',gen_random_uuid(),'deleted',true)));
end $$;

create function pg_temp.reject_selection(countries text[]) returns void language plpgsql as $$
begin
  perform public.set_profile_stamps(auth.uid(),countries);
  assert false,'Invalid selection accepted';
exception when invalid_parameter_value then null;
end $$;

set local role anon;
do $$ begin
  assert not has_function_privilege('public.profile_stamps(uuid)','execute');
  assert not has_function_privilege('public.set_profile_stamps(uuid,text[])','execute');
end $$;
set local role service_role;
do $$ begin
  assert not has_function_privilege('public.set_profile_stamps(uuid,text[])','execute');
  assert not has_function_privilege('public.profile_stamps(uuid)','execute');
end $$;
set local role authenticated;
do $$
declare a uuid; b uuid; c uuid; d uuid; first_jp uuid; second_jp uuid; invitation text; pair jsonb;
  empty jsonb:='{"featured":[]}'; chosen jsonb:='{"featured":["MA","JP"]}'; backup jsonb;
begin
  assert not has_table_privilege('wn_private.profile_stamp_slots','select,insert,update,delete');
  assert not has_function_privilege('wn_private.featured_stamps(uuid)','execute');
  assert not has_function_privilege('wn_private.passport_summary(uuid)','execute');
  assert not has_function_privilege('wn_private.export_before_profile_stamps()','execute');
  assert not has_function_privilege('wn_private.remove_profile_stamps()','execute');
  a:=pg_temp.member(1);
  perform public.ensure_private_account();
  first_jp:=pg_temp.visit('JP');
  assert public.profile_stamps(a)=empty;
  begin perform public.set_profile_stamps(a,array['JP']); assert false,'No friend profile yet';
  exception when insufficient_privilege then null; end;
  perform public.update_my_profile('Explorer','globe',false);
  second_jp:=pg_temp.visit('JP');
  perform pg_temp.visit('MA');
  perform pg_temp.visit('IT');
  perform public.sync_journal(a,gen_random_uuid(),
    '[{"country_id":"FR","field":"explored","sequence":1,"first_explored_at":1700000000,"last_explored_at":1700000000}]');
  assert public.set_profile_stamps(a,array['JP'])='{"featured":["JP"]}';
  assert public.set_profile_stamps(a,array['JP','MA'])='{"featured":["JP","MA"]}';
  assert public.set_profile_stamps(a,array['MA','JP'])=chosen;
  assert public.set_profile_stamps(a,array['MA','JP'])=chosen,'Retry preserves order';
  perform pg_temp.reject_selection(null);
  perform pg_temp.reject_selection(array['MA',null]);
  perform pg_temp.reject_selection(array['JP','JP']);
  perform pg_temp.reject_selection(array['JP','MA','IT']);
  perform pg_temp.reject_selection(array[['MA','JP']]);
  perform pg_temp.reject_selection(array['ma']);
  perform pg_temp.reject_selection(array['MA','ZZ']);
  perform pg_temp.reject_selection(array['FR']);
  assert public.profile_stamps(a)=chosen,'Rejected changes did not replace a valid shelf';
  assert public.list_friends()='[]' and public.get_my_profile()->>'share_exploration'='false';
  backup:=public.export_my_data();
  assert backup->'profile_stamps'=chosen->'featured' and backup->'passport_links'='[]'
    and jsonb_array_length(backup->'travel_visits')=4 and backup->'travel_ranking'='[]';
  invitation:=public.create_passport_invite(a)->>'token';

  b:=pg_temp.member(2);
  perform public.update_my_profile('Explorer','wave',false);
  assert pg_temp.pair(a) is null and not (public.preview_invite(invitation) ? 'featured');
  begin perform public.profile_stamps(a); assert false; exception when insufficient_privilege then null; end;
  begin perform public.profile_stamps(null); assert false; exception when insufficient_privilege then null; end;
  begin perform public.set_profile_stamps(a,'{}'); assert false; exception when insufficient_privilege then null; end;
  begin perform public.set_profile_stamps(null,'{}'); assert false; exception when insufficient_privilege then null; end;
  perform pg_temp.reject_selection(array['MA']);
  assert public.connect_friend(b,invitation)->>'status'='accepted';
  pair:=pg_temp.pair(a);
  assert pair->'theirs'='{"countries":["IT","JP","MA"],"explored_count":1,"featured":["MA","JP"]}',
    'Only already visible stamps in owner order';
  assert pair->'mine'='{"countries":[],"explored_count":0}','Empty shelf retains legacy shape';
  assert pair->'sent'='[]' and pair->'received'='[]';
  assert public.profile_stamps(b)=empty and public.export_my_data()->'profile_stamps'='[]';
  assert not (public.list_friends()->0 ? 'featured');
  begin perform public.profile_stamps(a); assert false; exception when insufficient_privilege then null; end;
  perform pg_temp.visit('US');
  perform public.set_profile_stamps(b,array['US']);

  c:=pg_temp.member(3);
  perform public.update_my_profile('Explorer','leaf',false);
  invitation:=public.create_invite()->>'token';
  perform pg_temp.member(1);
  assert public.accept_invite(invitation)->>'status'='accepted';
  assert not (pg_temp.pair(c) ? 'mine');
  assert pg_temp.pair(b)->'mine'=pair->'theirs' and pg_temp.pair(b)->'theirs'->'featured'='["US"]';
  perform pg_temp.remove_visit(first_jp);
  assert public.profile_stamps(a)=chosen,'Keep a selected country until the last visit is gone';
  perform pg_temp.remove_visit(second_jp);
  assert public.profile_stamps(a)='{"featured":["MA"]}';
  assert pg_temp.pair(b)->'mine'='{"countries":["IT","MA"],"explored_count":1,"featured":["MA"]}';
  perform pg_temp.reject_selection(array['JP']);
  perform pg_temp.visit('JP');
  assert public.profile_stamps(a)='{"featured":["MA"]}','Returning cannot reselect a stamp';
  assert public.set_profile_stamps(a,'{}')=empty;
  assert not (pg_temp.pair(b)->'mine' ? 'featured');
  perform public.set_profile_stamps(a,array['JP','MA']);
  perform pg_temp.member(3);
  assert not (pg_temp.pair(a) ? 'theirs') and pg_temp.pair(a)->'received'='[]','Legacy friend stays private';
  perform pg_temp.member(2);
  perform public.block_user(a);
  assert pg_temp.pair(a) is null;
  perform pg_temp.member(1);
  assert pg_temp.pair(b) is null;
  invitation:=public.create_passport_invite(a)->>'token';
  d:=pg_temp.member(4);
  perform public.update_my_profile('Explorer','sun',false);
  assert public.connect_friend(d,invitation)->>'status'='accepted';
  assert pg_temp.pair(a)->'theirs'->'featured'='["JP","MA"]';
end $$;

-- Even a stale slot with no matching visit cannot enter a summary.
reset role;
insert into wn_private.profile_stamp_slots values ('74000000-0000-4000-8000-000000000004',1,'IT');
set local role authenticated;
do $$ begin
  assert public.profile_stamps(auth.uid())='{"featured":[]}';
  assert not (pg_temp.pair('74000000-0000-4000-8000-000000000001')->'mine' ? 'featured');
  assert public.export_my_data()->'profile_stamps'='[]';
end $$;

-- A restriction closes the connection. Restoring the account cannot
-- republish the shelf. Account deletion also erases it independently.
reset role;
select public.moderate_user('74000000-0000-4000-8000-000000000001','restrict');
set local role authenticated;
do $$ declare a uuid:='74000000-0000-4000-8000-000000000001';
begin
  assert pg_temp.pair(a) is null;
  perform pg_temp.member(1);
  assert public.profile_stamps(a)='{"featured":[]}';
  begin perform public.set_profile_stamps(a,array['MA']); assert false; exception when insufficient_privilege then null; end;
end $$;
reset role;
select public.moderate_user('74000000-0000-4000-8000-000000000001','restore');
set local role authenticated;
do $$ begin
  assert public.profile_stamps(auth.uid())='{"featured":[]}';
  perform public.set_profile_stamps(auth.uid(),array['MA']);
  perform pg_temp.member(4);
  assert not (pg_temp.pair('74000000-0000-4000-8000-000000000001') ? 'theirs');
end $$;
reset role;
update public.wn_profiles set deleting_at=now() where id='74000000-0000-4000-8000-000000000001';
delete from auth.sessions where user_id='74000000-0000-4000-8000-000000000002';
set local role authenticated;
do $$ begin
  perform pg_temp.member(1);
  begin perform public.profile_stamps(auth.uid()); assert false; exception when insufficient_privilege then null; end;
  begin perform public.set_profile_stamps(auth.uid(),array['MA']); assert false; exception when insufficient_privilege then null; end;
  perform pg_temp.member(2);
  begin perform public.profile_stamps(auth.uid()); assert false; exception when invalid_authorization_specification then null; end;
  begin perform public.set_profile_stamps(auth.uid(),'{}'); assert false; exception when invalid_authorization_specification then null; end;
end $$;
reset role;
delete from auth.users where id='74000000-0000-4000-8000-000000000002';
do $$ begin
  assert not exists(select from wn_private.profile_stamp_slots where owner_id in
    ('74000000-0000-4000-8000-000000000001','74000000-0000-4000-8000-000000000002'));
end $$;

rollback;
\echo 'PASS: ordered profile stamps, owner access, validation, connected-only visibility, export, deletion and moderation.'
