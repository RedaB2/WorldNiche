-- Synthetic fixtures only. All test writes roll back.
begin;
set role anon;
do $$ begin
  assert not has_function_privilege('public.sync_travel_visits(uuid,bigint,jsonb,jsonb)', 'execute');
  assert not has_table_privilege('public.travel_visits', 'select');
end $$;
reset role;

set request.jwt.claims='{"sub":"00000000-0000-0000-0000-000000000001","session_id":"10000000-0000-0000-0000-000000000001"}';
set role authenticated;
do $$
declare
  u uuid := auth.uid(); r jsonb; a uuid := gen_random_uuid(); b uuid := gen_random_uuid();
  trip jsonb := jsonb_build_object('id',a,'countryId','FR','city','Lyon','styles',array['Art'],
    'year',2024,'month',2,'day',29,'memory','Private example','rating',4,'budget',2,'durationDays',4,'createdAt',1709251200);
  c jsonb := jsonb_build_object('id',a,'operation',gen_random_uuid(),'revision',0,'payload',trip,'deleted',false);
  ranking jsonb := jsonb_build_object('ids',array['FR'],'revision',0,'operation',gen_random_uuid());
  invalid jsonb; batch jsonb; cursor_revision bigint;
begin
  perform public.update_my_profile('Explorer','globe',true);
  assert public.sync_travel_visits(u,0,'[]')->'rows' = '[]', 'Exploration is never migrated to travel';
  begin
    perform public.sync_travel_visits('00000000-0000-0000-0000-000000000002',0,jsonb_build_array(c));
    assert false, 'Wrong owner';
  exception when insufficient_privilege then null; end;
  begin
    perform 1 from wn_private.travel_rankings;
    assert false, 'Private ranking table exposed';
  exception when insufficient_privilege then null; end;
  begin
    delete from public.travel_visits;
    assert false, 'Direct travel write';
  exception when insufficient_privilege then null; end;
  foreach invalid in array array[
    '{"year":2025}', '{"month":0}', '{"month":4,"day":31}', '{"month":null}', '{"year":9999}',
    '{"countryId":"XX"}', '{"rating":0}', '{"budget":4}', '{"durationDays":0}', '{"styles":["Art","Art"]}',
    '{"rating":"3"}', '{"memory":5}', '{"unexpected":"value"}', jsonb_build_object('memory',repeat('x',4001))
  ] loop
    begin
      perform public.sync_travel_visits(u,0,jsonb_build_array(jsonb_set(c,'{payload}',trip || invalid)));
      assert false, 'Invalid payload accepted: ' || invalid::text;
    exception when invalid_parameter_value then null; end;
  end loop;
  r := public.sync_travel_visits(u,0,jsonb_build_array(c),ranking);
  assert jsonb_array_length(r->'rows') = 1 and r->'rows' = r->'receipts';
  assert r->'ranking'->'ids' = '["FR"]' and r->'rows'->0->'payload' = trip;
  assert public.sync_travel_visits(u,0,jsonb_build_array(c),ranking) = r, 'Lost response retry is idempotent';
  assert public.sync_travel_visits(u,1,'[]')->'rows' = '[]', 'Cursor avoids a full download';
  assert public.export_my_data()->'travel_visits' = jsonb_build_array(trip);
  assert public.export_my_data()->'travel_ranking' = '["FR"]';
  assert (select count(*) from public.wn_explorations) = 0, 'Sharing never projects travel history';
  -- Unknown dates, partial dates and return visits have distinct IDs.
  perform public.sync_travel_visits(u,1,jsonb_build_array(jsonb_build_object('id',b,'operation',gen_random_uuid(),
    'revision',0,'payload',(trip - array['year','month','day']) || jsonb_build_object('id',b))));
  assert (select count(*) from public.travel_visits where not deleted) = 2;
  r := public.sync_travel_visits(u,2,jsonb_build_array(c || jsonb_build_object('revision',1,'operation',gen_random_uuid(),
    'payload',(trip - array['month','day']) || '{"memory":"Second device"}')));
  assert r->'rows'->0->'payload'->>'memory' = 'Second device';
  r := public.sync_travel_visits(u,3,jsonb_build_array(c));
  assert r->'receipts'->0->'payload'->>'memory' = 'Second device', 'Stale replay could not overwrite edit';
  perform public.sync_travel_visits(u,3,jsonb_build_array(jsonb_build_object('id',a,'operation',gen_random_uuid(),'revision',1,'deleted',true)));
  r := public.sync_travel_visits(u,0,jsonb_build_array(c));
  assert r->'receipts'->0->'deleted' = 'true' and r->'receipts'->0->'payload' = 'null', 'Deletion beats stale edits';
  assert r->'ranking'->'ids' = '["FR"]', 'A return trip keeps the country in the ranking';
  assert not exists(select from public.travel_visits where deleted and (country_id is not null or payload is not null));
  r := public.sync_travel_visits(u,4,jsonb_build_array(jsonb_build_object('id',b,'operation',gen_random_uuid(),'revision',2,'deleted',true)));
  assert r->'ranking'->'ids' = '[]', 'No ranking after final visit removed';
  assert public.export_my_data()->'travel_visits' = '[]', 'Removed memories excluded from export';
  r := public.sync_travel_visits(u,5,'[]',ranking);
  assert r->'ranking'->'ids' = '[]', 'Old ranking cannot resurrect a deleted country';
  begin
    perform public.sync_travel_visits(u,5,'[]',jsonb_build_object('operation',gen_random_uuid(),'revision',2,'ids',array['FR','FR']));
    assert false, 'Duplicate country ranking';
  exception when invalid_parameter_value then null; end;
  -- Restore walks stable revision pages, with a receipt for every request in
  -- a batch even if a receipt is newer than the first page.
  for i in 1..2 loop
    select jsonb_agg(jsonb_build_object('id',id,'operation',gen_random_uuid(),'revision',0,
      'payload',trip || jsonb_build_object('id',id))) into batch
    from (select gen_random_uuid() as id from generate_series(1,15)) v;
    r := public.sync_travel_visits(u,0,batch);
    assert jsonb_array_length(r->'receipts') = 15;
  end loop;
  assert r->>'more' = 'true' and jsonb_array_length(r->'rows') = 24;
  cursor_revision := (r->'rows'->23->>'revision')::bigint;
  r := public.sync_travel_visits(u,cursor_revision,'[]');
  assert r->>'more' = 'false' and jsonb_array_length(r->'rows') = 8;
  perform set_config('test.travel_invitation',public.create_invite()->>'token',true);
end $$;
set request.jwt.claims='{"sub":"00000000-0000-0000-0000-000000000002","session_id":"10000000-0000-0000-0000-000000000002"}';
do $$ begin
  perform public.update_my_profile('Reader','sun',true);
  perform public.accept_invite(current_setting('test.travel_invitation'));
  assert (select count(*) from public.travel_visits) = 0, 'Friends cannot select private visits';
  assert public.sync_travel_visits(auth.uid(),0,'[]')->'rows' = '[]';
  assert public.export_my_data()->'travel_ranking' = '[]';
  assert not (public.list_friends()::text like '%Private example%');
end $$;
reset role;

set request.jwt.claims='{"sub":"00000000-0000-0000-0000-000000000001","session_id":"10000000-0000-0000-0000-000000000001"}';
update public.wn_profiles set deleting_at = now() where id = auth.uid();
set role authenticated;
do $$ begin
  assert (select count(*) from public.travel_visits) = 0;
  begin
    perform public.export_my_data();
    assert false, 'Deletion export quarantine';
  exception when insufficient_privilege then null; end;
  begin
    perform public.sync_travel_visits(auth.uid(),0,'[]');
    assert false, 'Deletion quarantine';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
delete from auth.users where id = auth.uid();
do $$ begin
  assert not exists (select from public.travel_visits);
  assert not exists (select from wn_private.travel_rankings);
end $$;
rollback;
\echo 'Private visits, ranking, partial dates, retries, conflicts, restore, erasure and access checks passed.'
