-- Disposable PostgreSQL only. No real sessions, visits or ratings.
\set ON_ERROR_STOP on
begin;

insert into auth.users(id,email,email_confirmed_at)
  select ('75000000-0000-4000-8000-00000000000'||i)::uuid,'stars'||i||'@example.invalid',now()
  from generate_series(1,5) i;
insert into auth.sessions(id,user_id)
  select ('85000000-0000-4000-8000-00000000000'||i)::uuid,('75000000-0000-4000-8000-00000000000'||i)::uuid
  from generate_series(1,5) i;

create function pg_temp.member(i integer) returns uuid language plpgsql as $$
declare u uuid:=('75000000-0000-4000-8000-00000000000'||i)::uuid;
begin
  perform set_config('request.jwt.claims',json_build_object(
    'sub',u,'session_id','85000000-0000-4000-8000-00000000000'||i)::text,true);
  return u;
end $$;
create function pg_temp.visit(country text) returns uuid language plpgsql as $$
declare id uuid:=gen_random_uuid();
begin
  perform public.sync_travel_visits(auth.uid(),0,jsonb_build_array(jsonb_build_object(
    'id',id,'revision',0,'operation',gen_random_uuid(),'payload',jsonb_build_object(
      'id',id,'countryId',country,'year',2024,'createdAt',123,'rating',1,
      'memory','Private memory','city','Private city','styles','[]'::jsonb))));
  return id;
end $$;
-- What the app does: write the stars on every visit, sync, then rate.
create function pg_temp.sync_stars(country text,stars integer) returns void language sql as $$
  select public.sync_travel_visits(auth.uid(),0,(select jsonb_agg(jsonb_build_object(
    'id',r->>'id','operation',gen_random_uuid(),'revision',(r->>'revision')::bigint,'payload',
    (r->'payload')-'rating'||case when stars is null then '{}' else jsonb_build_object('rating',stars) end))
    from jsonb_array_elements(public.sync_travel_visits(auth.uid(),0,'[]')->'rows') r
    where r->'payload'->>'countryId'=country))
$$;
create function pg_temp.rate(country text,stars integer) returns void language plpgsql as $$
begin
  perform pg_temp.sync_stars(country,stars);
  perform public.rate_country(auth.uid(),country,stars);
end $$;
create function pg_temp.remove(visit uuid) returns void language sql as $$
  select public.sync_travel_visits(auth.uid(),0,jsonb_build_array(jsonb_build_object(
    'id',visit,'operation',gen_random_uuid(),'revision',
    (select (r->>'revision')::bigint from jsonb_array_elements(public.sync_travel_visits(auth.uid(),0,'[]')->'rows') r
      where r->>'id'=visit::text),'deleted',true)))
$$;

set local role anon;
do $$ begin
  begin perform public.rate_country(null,'MA',5); raise exception 'Anonymous rating accepted'; exception when insufficient_privilege then null; end;
  begin perform public.country_ratings(null); raise exception 'Anonymous averages exposed'; exception when insufficient_privilege then null; end;
end $$;

set local role authenticated;
do $$
declare a uuid; b uuid; first uuid; second uuid; result jsonb; review jsonb;
begin
  for i in 1..5 loop
    perform pg_temp.member(i);
    perform public.update_my_profile('Traveler','globe',false);
  end loop;
  a:=pg_temp.member(1);
  begin perform public.rate_country(a,'MA',5); raise exception 'Rated without a visit'; exception when insufficient_privilege then null; end;
  first:=pg_temp.visit('MA'); second:=pg_temp.visit('MA');
  assert public.export_my_data()->'country_stars'='[]'::jsonb,'Private visit rating must never be published';
  begin perform public.rate_country(a,'MA',0); raise exception 'Zero accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.rate_country(a,'MA',6); raise exception 'Six accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.rate_country(a,'ZZ',5); raise exception 'Unknown country accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.rate_country(a,null,5); raise exception 'Missing country accepted'; exception when invalid_parameter_value then null; end;
  begin perform 1 from wn_private.country_stars; raise exception 'Table exposed'; exception when insufficient_privilege then null; end;
  for n in 1..5 loop perform pg_temp.rate('MA',n); end loop;
  assert jsonb_array_length(public.export_my_data()->'country_stars')=1;
  assert public.export_my_data()->'country_stars'->0->>'rating'='5';
  assert public.country_ratings(a)='{}'::jsonb;

  -- Clearing on another device wins over an older choice delivered late.
  perform pg_temp.rate('MA',null);
  begin perform public.rate_country(a,'MA',5); raise exception 'Late stars came back'; exception when insufficient_privilege then null; end;
  assert public.export_my_data()->'country_stars'='[]'::jsonb;
  perform pg_temp.rate('MA',3);
  begin perform public.rate_country(a,'MA',5); raise exception 'Late stars replaced newer ones'; exception when insufficient_privilege then null; end;
  assert public.export_my_data()->'country_stars'->0->>'rating'='3';
  perform pg_temp.rate('MA',5);

  b:=pg_temp.member(2);
  begin perform public.rate_country(a,'MA',1); raise exception 'Forged owner accepted'; exception when insufficient_privilege then null; end;
  begin perform public.country_ratings(a); raise exception 'Forged reader accepted'; exception when insufficient_privilege then null; end;
  perform pg_temp.visit('MA'); perform pg_temp.rate('MA',4);
  assert public.country_ratings(b)='{}'::jsonb,'Two travelers stay hidden';

  -- A review from an installed 2.0 app counts, and its response is unchanged.
  b:=pg_temp.member(3);
  perform public.publish_country_review(b,'MA',pg_temp.visit('MA'),null,4,'solo','art',2,null,null);
  result:=public.country_ratings(b);
  assert result='{"MA":{"count":3,"rating":4.3}}'::jsonb,result::text;
  review:=public.country_reviews(b,'MA');
  assert review->>'count'='1' and review->'mine'->>'trip'='solo';
  perform pg_temp.rate('MA',1);
  result:=public.country_ratings(b);
  assert result->'MA'->>'count'='3' and result->'MA'->>'rating'='3.3','Latest rating counts once';
  assert public.country_reviews(b,'MA')=review,'Older apps keep their review';

  -- The average cannot be probed with a block.
  perform public.review_action(pg_temp.member(4),(review->'mine'->>'id')::uuid,'block',null);
  assert public.country_ratings(pg_temp.member(4))=result;

  b:=pg_temp.member(3);
  perform pg_temp.rate('MA',null);
  perform pg_temp.rate('MA',null);
  assert public.country_reviews(b,'MA')->>'mine' is null and public.export_my_data()->'country_stars'='[]'::jsonb;
  assert public.country_ratings(b)='{}'::jsonb;
  perform pg_temp.rate('MA',3);

  a:=pg_temp.member(1);
  perform pg_temp.remove(first);
  assert public.country_ratings(a)->'MA'->>'count'='3','A second visit keeps the rating';
  perform pg_temp.remove(second);
  assert public.country_ratings(a)='{}'::jsonb and public.export_my_data()->'country_stars'='[]'::jsonb;
  perform pg_temp.visit('MA');
  assert public.export_my_data()->'country_stars'='[]'::jsonb,'Returning does not restore old stars';
  perform pg_temp.rate('MA',5);
  assert public.country_ratings(a)->'MA'->>'rating'='4.0';
end $$;

reset role;
select wn_private.moderate_user('75000000-0000-4000-8000-000000000003','restrict');
set local role authenticated;
do $$ declare u uuid:=pg_temp.member(3); begin
  assert public.country_ratings(pg_temp.member(1))='{}'::jsonb,'Restricted traveler counted';
  perform pg_temp.member(3);
  begin perform public.rate_country(u,'MA',5); raise exception 'Restricted rating accepted'; exception when insufficient_privilege then null; end;
  perform public.rate_country(u,'MA',null);
end $$;
reset role;
insert into wn_private.rate_events(user_id,action)
  select '75000000-0000-4000-8000-000000000002','rate_country_hour' from generate_series(1,240);
set local role authenticated;
do $$ declare u uuid:=pg_temp.member(2); begin
  begin perform public.rate_country(u,'MA',2); raise exception 'Quota bypassed'; exception when sqlstate 'PT429' then null; end;
  perform public.authorize_deletion();
  begin perform public.country_ratings(u); raise exception 'Deleting account can read'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  assert not exists (select from wn_private.country_stars where owner_id='75000000-0000-4000-8000-000000000002');
end $$;
delete from auth.users where id='75000000-0000-4000-8000-000000000001';
do $$ begin assert not exists (select from wn_private.country_stars); end $$;
rollback;
\echo 'PASS: country stars need a visit, count once, stay anonymous and leave with the visit or account.'
