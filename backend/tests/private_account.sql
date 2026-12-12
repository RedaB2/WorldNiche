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
set local role anon;
do $$ begin
  begin perform public.ensure_private_account(); raise exception 'Anonymous bootstrap';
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
rollback;
