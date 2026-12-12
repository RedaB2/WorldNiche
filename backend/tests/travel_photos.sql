begin;
set local role anon;
do $$ begin
  assert not has_function_privilege('public.travel_photos(uuid,text,uuid,uuid,bigint,double precision,text)','execute');
  assert not has_schema_privilege('wn_private','usage');
end $$;
reset role;
set local request.jwt.claims='{"sub":"00000000-0000-0000-0000-000000000001","session_id":"10000000-0000-0000-0000-000000000001"}';
set local role authenticated;
do $$
declare
  u uuid:=auth.uid(); trip uuid:=gen_random_uuid(); photo uuid:=gen_random_uuid();
  img text:=replace(encode(decode('ffd8ffdb'||repeat('11',120)||'ffd9','hex'),'base64'),E'\n','');
  v jsonb:=jsonb_build_object('id',trip,'countryId','FR','city','','styles','[]'::jsonb,'memory','','createdAt',123);
  r jsonb;
begin
  perform public.update_my_profile('Explorer','globe',true);
  assert not has_table_privilege('wn_private.travel_photos', 'select');
  begin
    perform public.travel_photos(u,'upload',photo,trip,0,123,img);
    assert false, 'Photo without a visit';
  exception when insufficient_privilege then null; end;
  perform public.sync_travel_visits(u,0,jsonb_build_array(jsonb_build_object(
      'id',trip,'operation',gen_random_uuid(),'revision',0,'payload',v)));
  begin
    perform public.travel_photos(u,'upload',photo,trip,0,123,
        encode(decode('ffd8ffe1'||repeat('11',120)||'ffd9','hex'),'base64'));
    assert false, 'Photo with EXIF accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.travel_photos(u,'upload',photo,trip,0,123,repeat('a',1048577));
    assert false, 'Oversized photo';
  exception when invalid_parameter_value then null; end;
  r:=public.travel_photos(u,'upload',photo,trip,0,123,img);
  assert r=public.travel_photos(u,'upload',photo,trip,0,123,img);
  assert public.travel_photos(u,'fetch',photo)->>'content'=img;
  assert public.travel_photos(u,'list')->'records'=r->'records';
  assert not (public.travel_photos(u,'list')::text like '%'||img||'%');
  assert public.travel_photos(u,'remove',photo,trip)->'records'->0->>'deleted'='true';
  assert public.travel_photos(u,'upload',photo,trip,0,123,img)->'records'->0->>'deleted'='true';
  assert public.travel_photos(u,'fetch',photo)->>'content' is null;
  for i in 1..8 loop
    photo:=gen_random_uuid();
    perform public.travel_photos(u,'upload',photo,trip,0,123,img);
  end loop;
  begin
    perform public.travel_photos(u,'upload',gen_random_uuid(),trip,0,123,img);
    assert false, 'Ninth photo';
  exception when invalid_parameter_value then null; end;
  perform set_config('test.photo',photo::text,true);
  perform set_config('test.photo_trip',trip::text,true);
  perform set_config('test.photo_invite',public.create_invite()->>'token',true);
end $$;

set local request.jwt.claims='{"sub":"00000000-0000-0000-0000-000000000002","session_id":"10000000-0000-0000-0000-000000000002"}';
do $$
declare photo uuid:=current_setting('test.photo')::uuid;
begin
  perform public.update_my_profile('Reader','sun',true);
  perform public.accept_invite(current_setting('test.photo_invite'));
  assert public.travel_photos(auth.uid(),'list')->'records'='[]';
  begin
    perform public.travel_photos('00000000-0000-0000-0000-000000000001','fetch',photo);
    assert false, 'Forged owner';
  exception when insufficient_privilege then null; end;
  begin
    perform public.travel_photos(auth.uid(),'fetch',photo);
    assert false, 'Friend read private photo';
  exception when insufficient_privilege then null; end;
  begin
    perform public.travel_photos(auth.uid(),'remove',photo,current_setting('test.photo_trip')::uuid);
    assert false, 'Deleted a friend’s photo';
  exception when insufficient_privilege then null; end;
end $$;
set local request.jwt.claims='{"sub":"00000000-0000-0000-0000-000000000001","session_id":"10000000-0000-0000-0000-000000000001"}';
do $$ begin
  perform public.sync_travel_visits(auth.uid(),1,jsonb_build_array(jsonb_build_object(
    'id',current_setting('test.photo_trip')::uuid,'operation',gen_random_uuid(),'revision',1,'deleted',true)));
  assert public.travel_photos(auth.uid(),'fetch',current_setting('test.photo')::uuid)->>'content' is null;
  assert jsonb_array_length(public.travel_photos(auth.uid(),'list',p_since=>10)->'records')=8;
end $$;
reset role;
do $$ begin assert not exists(select from wn_private.travel_photos where content is not null or created_at<>0); end $$;
delete from auth.users where id=auth.uid();
do $$ begin assert not exists(select from wn_private.travel_photos); end $$;
rollback;
\echo 'Private JPEG ownership, retry, metadata, quota, deletion and cleanup checks passed.'
