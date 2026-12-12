\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,email_confirmed_at)
select ('71000000-0000-4000-8000-00000000000'||i)::uuid,'postcard'||i||'@example.invalid',now()
  from generate_series(1,3) i;
insert into auth.sessions(id,user_id)
select ('81000000-0000-4000-8000-00000000000'||i)::uuid,('71000000-0000-4000-8000-00000000000'||i)::uuid
  from generate_series(1,3) i;
create function pg_temp.reader(i integer) returns uuid language plpgsql as $$
declare u uuid:=('71000000-0000-4000-8000-00000000000'||i)::uuid;
begin
  perform set_config('request.jwt.claims',json_build_object('sub',u,'session_id','81000000-0000-4000-8000-00000000000'||i)::text,true);
  return u;
end $$;
set local role anon;
do $$ begin
  begin perform public.friend_postcards(null); raise exception 'Guest access'; exception when insufficient_privilege then null; end;
end $$;
set local role authenticated;
do $$
declare a uuid:=pg_temp.reader(1); b uuid; e uuid; trip uuid:=gen_random_uuid(); card uuid;
  message jsonb; link text; v jsonb;
begin
  perform public.update_my_profile('Unapproved name','globe',true);
  v:=jsonb_build_object('id',trip,'countryId','JP','year',2024,'month',4,'createdAt',123,'city','Private city',
    'memory','Secret','rating',5,'styles','["Music","History","Unapproved"]'::jsonb);
  perform public.sync_travel_visits(a,0,jsonb_build_array(jsonb_build_object(
    'id',trip,'revision',0,'operation',gen_random_uuid(),'payload',v)));
  link:=public.create_invite()->>'token';
  b:=pg_temp.reader(2);
  perform public.update_my_profile('Explorer','globe',false);
  perform public.accept_invite(link);
  e:=pg_temp.reader(3);
  perform public.update_my_profile('Explorer','globe',true);
  perform pg_temp.reader(1);
  assert public.friend_postcards(a)='[]'::jsonb,'Visit is private by default';
  begin perform public.send_postcard(a,e,trip,'JP',null,'{}'); raise exception 'Stranger accepted';
    exception when insufficient_privilege then null; end;
  begin perform public.send_postcard(b,a,trip,'JP',null,'{}'); raise exception 'Forged sender accepted';
    exception when insufficient_privilege then null; end;
  begin perform public.send_postcard(a,b,trip,'JP',2023,'{}'); raise exception 'Wrong year accepted';
    exception when invalid_parameter_value then null; end;
  begin perform public.send_postcard(a,b,trip,'IT',null,'{}'); raise exception 'Wrong country accepted';
    exception when invalid_parameter_value then null; end;
  begin perform public.send_postcard(a,b,trip,'JP',null,'{Food}'); raise exception 'Wrong style accepted';
    exception when invalid_parameter_value then null; end;
  begin perform public.send_postcard(a,b,trip,'JP',null,'{Unapproved}'); raise exception 'Arbitrary text accepted';
    exception when check_violation then null; end;
  perform public.send_postcard(a,b,trip,'JP',null,'{}');
  perform public.send_postcard(a,b,trip,'JP',null,'{}');
  assert jsonb_array_length(public.friend_postcards(a))=1,'Duplicate card';
  assert jsonb_array_length(public.export_my_data()->'sent_postcards')=1;
  perform pg_temp.reader(2);
  message:=public.friend_postcards(b)->0;
  assert message->>'country_id'='JP' and message->>'name'='Explorer' and message->>'year' is null;
  assert message->'styles'='[]'::jsonb and message->>'sent'='false';
  assert not (message ?| array['visit_id','city','memory','photos','month','day','rating','sender','recipient']);
  assert message::text not like '%Secret%' and message::text not like '%Private%' and message::text not like '%Unapproved%';
  card:=(message->>'id')::uuid;
  assert public.export_my_data()->'sent_postcards'='[]'::jsonb;
  assert not exists (select from public.travel_visits);
  begin perform 1 from wn_private.friend_postcards; raise exception 'Grants exposed'; exception when insufficient_privilege then null; end;
  begin perform public.revoke_postcard(b,card); raise exception 'Foreign revoke accepted'; exception when insufficient_privilege then null; end;
  perform pg_temp.reader(3);
  assert public.friend_postcards(e)='[]'::jsonb;
  begin perform public.friend_postcards(a); raise exception 'Wrong owner accepted'; exception when insufficient_privilege then null; end;
  perform pg_temp.reader(1);
  perform public.revoke_postcard(a,card);
  perform pg_temp.reader(2);
  assert public.friend_postcards(b)='[]'::jsonb,'Revoked access persisted';
  perform pg_temp.reader(1);
  perform public.send_postcard(a,b,trip,'JP',2024,'{Music}');
  v:=v||'{"year":2025,"styles":["Food"]}'::jsonb;
  perform public.sync_travel_visits(a,1,jsonb_build_array(jsonb_build_object(
    'id',trip,'revision',1,'operation',gen_random_uuid(),'payload',v)));
  perform pg_temp.reader(2);
  message:=public.friend_postcards(b)->0;
  assert message->>'year'='2024' and message->'styles'='["Music"]'::jsonb,'Private edit leaked';
  perform pg_temp.reader(1);
  perform public.update_my_profile('Explorer','globe',false);
  begin perform public.send_postcard(a,b,trip,'JP',null,'{}'); raise exception 'Opt-out bypassed';
    exception when insufficient_privilege then null; end;
  perform public.update_my_profile('Explorer','globe',true);
  assert public.friend_postcards(a)='[]'::jsonb,'Opt-in revived revoked postcard';
  perform public.send_postcard(a,b,trip,'JP',2025,'{Food}');
  perform public.remove_friend(b);
  link:=public.create_invite()->>'token';
  perform pg_temp.reader(2);
  perform public.accept_invite(link);
  assert public.friend_postcards(b)='[]'::jsonb,'Reconnection restored stale grant';
  perform pg_temp.reader(1);
  perform public.send_postcard(a,b,trip,'JP',null,'{}');
  perform public.sync_travel_visits(a,2,jsonb_build_array(jsonb_build_object(
    'id',trip,'revision',2,'operation',gen_random_uuid(),'deleted',true)));
  assert public.friend_postcards(a)='[]'::jsonb,'Visit tombstone did not revoke card';
  begin perform public.send_postcard(a,b,trip,'JP',null,'{}'); raise exception 'Deleted visit shared';
    exception when invalid_parameter_value then null; end;
  trip:=gen_random_uuid();
  perform public.sync_travel_visits(a,3,jsonb_build_array(jsonb_build_object(
    'id',trip,'revision',0,'operation',gen_random_uuid(),'payload',v||jsonb_build_object('id',trip))));
  perform public.send_postcard(a,b,trip,'JP',null,'{}');
  link:=public.create_invite()->>'token';
  perform pg_temp.reader(3);
  perform public.accept_invite(link);
  -- Incoming cards are independent of this recipient's own exploration setting.
  perform public.update_my_profile('Explorer','globe',false);
  perform pg_temp.reader(1);
  perform public.send_postcard(a,e,trip,'JP',2025,'{}');
  perform set_config('test.postcard_trip',trip::text,true);
  perform pg_temp.reader(2);
  perform public.block_user(a);
  perform pg_temp.reader(1);
  assert jsonb_array_length(public.friend_postcards(a))=1,'Block leaked or removed other recipient';
  begin perform public.send_postcard(a,b,trip,'JP',null,'{}'); raise exception 'Blocked friend accepted';
    exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare e uuid:='71000000-0000-4000-8000-000000000003';
begin
  perform wn_private.moderate_user(e,'restrict');
  assert not exists(select from wn_private.friend_postcards where recipient=e),'Restricted recipient retained a grant';
  perform wn_private.moderate_user(e,'restore');
end $$;
set local role authenticated;
do $$
declare e uuid:=pg_temp.reader(3); a uuid;
begin
  assert public.friend_postcards(e)='[]'::jsonb,'Restoring recipient reopened access';
  a:=pg_temp.reader(1);
  assert public.friend_postcards(a)='[]'::jsonb,'Sender retained an unrevokable grant';
  perform public.send_postcard(a,e,current_setting('test.postcard_trip')::uuid,'JP',2025,'{}');
  perform pg_temp.reader(3);
  assert jsonb_array_length(public.friend_postcards(e))=1,'Explicit reshare failed after restoration';
end $$;
reset role;
delete from auth.users where id='71000000-0000-4000-8000-000000000003';
do $$ begin assert not exists(select from wn_private.friend_postcards); end $$;
rollback;
\echo 'PASS: selected friend, visit ownership, preview, private edits, revocation, opt-out, blocks, restriction, restoration and deletion.'
