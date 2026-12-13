\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,email_confirmed_at)
values ('61000000-0000-4000-8000-100000000001','private@example.invalid',now());
insert into auth.sessions(id,user_id)
values ('61000000-0000-4000-8000-200000000001','61000000-0000-4000-8000-100000000001');
insert into auth.users(id,email,email_confirmed_at)
values ('61000000-0000-4000-8000-100000000002','observer@example.invalid',now());
insert into auth.sessions(id,user_id)
values ('61000000-0000-4000-8000-200000000002','61000000-0000-4000-8000-100000000002');
insert into auth.users(id,email,email_confirmed_at)
values ('61000000-0000-4000-8000-100000000003','reviewer@example.invalid',now());
insert into auth.sessions(id,user_id)
values ('61000000-0000-4000-8000-200000000003','61000000-0000-4000-8000-100000000003');
set local role anon;
do $$ begin
  begin perform public.ensure_private_account(); raise exception 'Anonymous bootstrap';
  exception when insufficient_privilege then null; end;
  begin perform public.moderate_user('61000000-0000-4000-8000-100000000003','restore'); raise exception 'Anonymous moderation';
  exception when insufficient_privilege then null; end;
end $$;
set local role authenticated;
do $$
declare u uuid := '61000000-0000-4000-8000-100000000001';
  observer uuid := '61000000-0000-4000-8000-100000000002';
  prior jsonb; link text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub',u,'session_id','61000000-0000-4000-8000-200000000001')::text, true);
  if public.ensure_private_account() is distinct from u then raise exception 'Wrong owner'; end if;
  if public.get_my_profile() is not null or not exists(select from public.wn_profiles where id=u and not share_exploration)
    then raise exception 'Unexpected profile or sharing'; end if;
  perform public.sync_journal(u,gen_random_uuid(),'[{"country_id":"JP","field":"note","sequence":1,"note":"Private"}]');
  perform public.sync_travel_visits(u,0,'[]',null);
  perform public.sync_journal(u,gen_random_uuid(),
    '[{"country_id":"JP","field":"explored","sequence":2,"first_explored_at":1700000000,"last_explored_at":1700000000}]');
  if exists(select from public.wn_explorations where user_id=u) then raise exception 'Shared reading'; end if;
  begin perform public.create_invite(); raise exception 'Invited without profile';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims', json_build_object('sub',observer,'session_id','61000000-0000-4000-8000-200000000002')::text, true);
  perform public.update_my_profile('Observer','leaf',true);
  link := public.create_invite()->>'token';
  if exists(select from public.wn_profiles where id=u) or exists(select from public.wn_journal where user_id=u)
     or public.list_friends() <> '[]'::jsonb or public.quiz_standings()::text like '%'||u::text||'%'
     or public.country_reviews(observer,'JP')->'reviews' <> '[]'::jsonb
    then raise exception 'Private account visible to another user'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub',u,'session_id','61000000-0000-4000-8000-200000000001')::text, true);
  begin perform public.accept_invite(link); raise exception 'Accepted without profile';
  exception when insufficient_privilege then null; end;
  perform public.update_my_profile('Chosen','leaf',false);
  prior := public.set_profile_check_consent(false);
  perform public.ensure_private_account();
  if public.get_my_profile() is distinct from prior then raise exception 'Upgrade changed opt-out'; end if;
  if public.accept_invite(link)->>'status' is distinct from 'accepted' then raise exception 'Friend setup failed'; end if;
  perform public.ensure_private_account();
  if exists(select from public.wn_explorations where user_id=u) then raise exception 'Upgrade enabled sharing'; end if;
  perform public.update_my_profile('Chosen','globe',null);
  if exists(select from public.wn_profiles where id=u and share_exploration) then raise exception 'Edit enabled sharing'; end if;
  perform public.update_my_profile('Chosen','leaf',true);
  perform public.update_my_profile('Chosen','globe',null);
  if not exists(select from public.wn_profiles where id=u and share_exploration) then raise exception 'Edit revoked sharing'; end if;
  prior := public.set_profile_check_consent(false);
  perform public.ensure_private_account();
  if public.get_my_profile() is distinct from prior then raise exception 'Retry changed existing profile'; end if;
end $$;
reset role;
update public.wn_profiles set deleting_at=now() where id='61000000-0000-4000-8000-100000000001';
set local role authenticated;
do $$ begin
  begin perform public.ensure_private_account(); raise exception 'Reopened deleting account';
  exception when insufficient_privilege then null; end;
end $$;

-- Observe the author's review from a second account, then resume as the author.
reset role;
create function pg_temp.review_count() returns int language plpgsql as $$
declare claims text := current_setting('request.jwt.claims'); n int;
begin
  perform set_config('request.jwt.claims','{"sub":"61000000-0000-4000-8000-100000000002","session_id":"61000000-0000-4000-8000-200000000002"}',true);
  n := (public.country_reviews(auth.uid(),'JP')->>'count')::int;
  perform set_config('request.jwt.claims',claims,true);
  return n;
end $$;
set local role authenticated;
do $$
declare u uuid := '61000000-0000-4000-8000-100000000003'; trip uuid := gen_random_uuid();
begin
  perform set_config('request.jwt.claims',json_build_object('sub',u,'session_id','61000000-0000-4000-8000-200000000003')::text,true);
  perform public.ensure_private_account();
  perform public.sync_travel_visits(u,0,jsonb_build_array(jsonb_build_object(
    'id',trip,'revision',0,'operation',gen_random_uuid(),'payload',jsonb_build_object(
    'id',trip,'countryId','JP','createdAt',123,'city','','memory','','styles','[]'::jsonb))));
  perform public.publish_country_review(u,'JP',trip,null,4,'solo','art',null,null,null);
  assert public.get_my_profile() is null and pg_temp.review_count()=1, 'Deliberate private-account review';
end $$;
set local role service_role;
select public.moderate_user('61000000-0000-4000-8000-100000000003','restrict');
select public.moderate_user('61000000-0000-4000-8000-100000000003','restrict');
reset role;
savepoint account_erasure;
do $$ begin
  assert exists(select from wn_private.private_account_restrictions where user_id=auth.uid())
    and not exists(select from wn_private.profile_moderation where user_id=auth.uid());
  delete from auth.users where id=auth.uid();
  assert not exists(select from wn_private.private_account_restrictions where user_id=auth.uid()), 'Erased restriction retained';
end $$;
rollback to savepoint account_erasure;
set local role authenticated;
do $$
declare u uuid := auth.uid(); mine jsonb;
begin
  perform public.ensure_private_account();
  assert public.get_my_profile() is null and pg_temp.review_count()=0, 'Repeat restriction must hide the review without creating a profile';
  mine := public.country_reviews(u,'JP')->'mine';
  assert (mine->>'hidden')::boolean;
  begin perform public.publish_country_review(u,'JP',(mine->>'visit_id')::uuid,(mine->>'id')::uuid,5,'solo','art',null,null,null);
    raise exception 'Restricted private account published'; exception when insufficient_privilege then null; end;
  begin perform public.moderate_user(u,'restore'); raise exception 'Self-restore'; exception when insufficient_privilege then null; end;
  begin perform wn_private.moderate_user(u,'restore'); raise exception 'Private self-restore'; exception when insufficient_privilege then null; end;
  begin delete from wn_private.private_account_restrictions where user_id=u; raise exception 'Direct restriction write';
    exception when insufficient_privilege then null; end;
  begin perform 1 from wn_private.private_account_restrictions; raise exception 'Exposed restrictions';
    exception when insufficient_privilege then null; end;
end $$;
set local role service_role;
select public.moderate_user('61000000-0000-4000-8000-100000000003','restore');
set local role authenticated;
do $$
declare u uuid := auth.uid(); mine jsonb;
begin
  assert public.get_my_profile() is null and pg_temp.review_count()=1, 'Restore before profile setup';
  begin perform public.create_invite(); raise exception 'Restoration created a friend profile';
    exception when insufficient_privilege then null; end;
  mine := public.country_reviews(u,'JP')->'mine';
  perform public.publish_country_review(u,'JP',(mine->>'visit_id')::uuid,(mine->>'id')::uuid,5,'solo','art',null,null,null);
end $$;
set local role service_role;
select public.moderate_user('61000000-0000-4000-8000-100000000003','restrict');
set local role authenticated;
do $$ begin
  perform public.update_my_profile('Explorer','globe',true);
  perform public.set_profile_check_consent(false);
  perform public.ensure_private_account();
  perform public.update_my_profile('Explorer','leaf',true);
  assert public.get_my_profile() @> '{"community_restricted":true,"share_exploration":false}' and pg_temp.review_count()=0,
    'Setup or retry lost restriction';
  begin perform public.create_invite(); raise exception 'Restricted invite'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  assert exists(select from wn_private.profile_moderation where user_id=auth.uid() and restricted_at is not null)
    and not exists(select from wn_private.private_account_restrictions where user_id=auth.uid()), 'Restriction transfer';
end $$;
set local role service_role;
select public.moderate_user('61000000-0000-4000-8000-100000000003','restore');
set local role authenticated;
do $$ begin
  assert public.get_my_profile() @> '{"community_restricted":false,"share_exploration":false,"profile_check_consent_recorded":true,"automatic_profile_checks_enabled":false}'
    and pg_temp.review_count()=1, 'Restore must preserve sharing and consent choices';
  assert public.update_my_profile('Explorer','leaf',true) @> '{"share_exploration":true}', 'Deliberate sharing after release';
end $$;
set local role service_role;
select public.moderate_user('61000000-0000-4000-8000-100000000003','restrict');
set local role authenticated;
do $$ begin
  assert public.get_my_profile() @> '{"community_restricted":true,"share_exploration":false}' and pg_temp.review_count()=0,
    'Existing profile restriction';
end $$;
rollback;
\echo 'PASS: private owner bootstrap, review restriction, restoration, optional profile setup and sharing.'
