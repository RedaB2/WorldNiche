begin;

-- Only an invitation issued and accepted with the new disclosure authorizes
-- automatic sharing. No existing relationship, invitation or preference changes.
alter table wn_private.invites add column passport_state text not null default 'legacy'
  check (passport_state in ('legacy','pending','claimed'));
alter table wn_private.passport_versions add column connected boolean not null default false;

create function wn_private.create_passport_invite(p_owner uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare invitation jsonb;
begin
  if p_owner is distinct from wn_private.require_sharing_user() then
    raise exception 'Account changed.' using errcode='42501';
  end if;
  invitation := wn_private.create_invite();
  update wn_private.invites set passport_state='pending'
    where token_hash=extensions.digest(invitation->>'token','sha256') and owner_id=p_owner;
  if not found then raise exception 'Invitation unavailable.'; end if;
  return invitation;
end $$;

-- Preserve the existing preview contract. Reading metadata never connects anyone.
create or replace function wn_private.preview_invite(p_token text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.require_sharing_user(); invitation wn_private.invites; p public.wn_profiles; already boolean;
begin
  perform wn_private.consume_rate(u,'invite_preview',60,interval '1 hour');
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then return '{"status":"unavailable"}'; end if;
  select * into invitation from wn_private.invites
    where token_hash=extensions.digest(p_token,'sha256') and revoked_at is null and expires_at>now();
  if not found or wn_private.are_blocked(u,invitation.owner_id) or wn_private.community_restricted(invitation.owner_id)
    then return '{"status":"unavailable"}'; end if;
  if invitation.owner_id=u then return '{"status":"self"}'; end if;
  already:=wn_private.are_friends(u,invitation.owner_id);
  if invitation.passport_state='claimed' and not already then return '{"status":"unavailable"}'; end if;
  select * into p from public.wn_profiles where id=invitation.owner_id and deleting_at is null;
  if not found then return '{"status":"unavailable"}'; end if;
  return jsonb_build_object('status','available','display_name',p.display_name,'avatar',p.avatar,
    'expires_at',invitation.expires_at,'already_friends',already,
    'shares_passport',invitation.passport_state='pending' and not already);
end $$;

-- Both clients lock the same invitation before the pair. A single-use invitation
-- cannot reconnect a removed friend, even when a legacy client accepted it.
create function wn_private.connect_friend(p_owner uuid,p_token text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  u uuid:=wn_private.require_sharing_user();
  invitation wn_private.invites;
  peer uuid;
  already boolean;
begin
  if p_owner is not null and p_owner<>u then raise exception 'Account changed.' using errcode='42501'; end if;
  perform wn_private.consume_rate(u,'invite_accept',30,interval '1 hour');
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then return '{"status":"unavailable"}'; end if;
  select * into invitation from wn_private.invites
    where token_hash=extensions.digest(p_token,'sha256') and revoked_at is null and expires_at>now() for update;
  if not found then return '{"status":"unavailable"}'; end if;
  peer:=invitation.owner_id;
  if peer=u then return '{"status":"self"}'; end if;
  perform pg_advisory_xact_lock(hashtextextended(least(u,peer)::text||greatest(u,peer)::text,1));
  if wn_private.are_blocked(u,peer) then return '{"status":"unavailable"}'; end if;
  perform 1 from public.wn_profiles where id in (u,peer) order by id for update;
  if wn_private.community_restricted(u) or wn_private.community_restricted(peer)
    or exists(select from public.wn_profiles where id in (u,peer) and deleting_at is not null)
    then return '{"status":"unavailable"}'; end if;
  already:=wn_private.are_friends(u,peer);
  if not already and (invitation.passport_state='claimed' or (p_owner is not null and invitation.passport_state<>'pending'))
    then return '{"status":"unavailable"}'; end if;
  if invitation.passport_state='pending' then
    update wn_private.invites set passport_state='claimed' where token_hash=invitation.token_hash;
  end if;
  if already then return jsonb_build_object('status','already_friends','friend_id',peer); end if;
  if (select count(*) from public.wn_friendships where u in (user_low,user_high))>=500 or
     (select count(*) from public.wn_friendships where peer in (user_low,user_high))>=500
    then raise exception 'Friend limit reached.'; end if;
  insert into public.wn_friendships(user_low,user_high) values(least(u,peer),greatest(u,peer));
  if p_owner is not null then
    update wn_private.passport_versions set connected=true
      where user_low=least(u,peer) and user_high=greatest(u,peer);
  end if;
  return jsonb_build_object('status','accepted','friend_id',peer);
end $$;

create or replace function wn_private.accept_invite(p_token text) returns jsonb
language sql security definer set search_path='' as $$
  select wn_private.connect_friend(null,p_token)
$$;
create function public.create_passport_invite(p_owner uuid) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.create_passport_invite(p_owner) $$;
create function public.connect_friend(p_owner uuid,p_token text) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.connect_friend(p_owner,p_token) $$;
revoke all on function wn_private.create_passport_invite(uuid),public.create_passport_invite(uuid),
  wn_private.connect_friend(uuid,text),public.connect_friend(uuid,text) from public,anon,authenticated,service_role;
grant execute on function wn_private.create_passport_invite(uuid),public.create_passport_invite(uuid),
  wn_private.connect_friend(uuid,text),public.connect_friend(uuid,text) to authenticated;

-- The same restriction and deletion triggers that erase individual grants
-- permanently end the shared Passport. A restoration cannot reinstate access.
create or replace function wn_private.clear_passport_stamps() returns trigger
language plpgsql security definer set search_path='' as $$
declare subject uuid;
begin
  if tg_table_name='travel_visits' then
    delete from wn_private.passport_stamps where sender=old.owner_id and visit_id=old.id;
  else
    if tg_table_name='profile_moderation' then subject:=new.user_id; else subject:=new.id; end if;
    update wn_private.passport_versions set connected=false, version=gen_random_uuid() where subject in (sender,recipient);
    delete from wn_private.passport_stamps where subject in (sender,recipient);
  end if;
  return new;
end $$;

-- Older clients can still manage their existing, individually chosen visits.
-- Never mix those richer grants into a country-only connection.
create function wn_private.check_manual_stamp() returns trigger
language plpgsql set search_path='' as $$
begin
  if exists(select from wn_private.passport_versions
    where sender=new.sender and recipient=new.recipient and connected) then
    raise exception 'This friendship already shares countries.' using errcode='42501';
  end if;
  return new;
end $$;
revoke all on function wn_private.check_manual_stamp() from public,anon,authenticated,service_role;
create trigger check_manual_stamp before insert on wn_private.passport_stamps
  for each row execute function wn_private.check_manual_stamp();

-- One stamp per country, in code order. Never disclose visit order, repeated
-- trips, source IDs, or the countries that make up the exploration total.
create function wn_private.passport_summary(p_user uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object(
    'countries', coalesce((select jsonb_agg(distinct country_id order by country_id)
      from public.travel_visits where owner_id=p_user and not deleted),'[]'),
    'explored_count', (select count(*) from public.wn_journal where user_id=p_user and last_explored_at is not null))
$$;
revoke all on function wn_private.passport_summary(uuid) from public,anon,authenticated,service_role;

create or replace function wn_private.friend_passports(p_owner uuid,p_after uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.require_sharing_user(); result jsonb;
begin
  if p_owner is distinct from u then raise exception 'Account changed.' using errcode='42501'; end if;
  perform wn_private.consume_rate(u,'read_passports',360,interval '1 hour');
  -- Keep both directions together on each page, including large legacy pairs.
  with friends as materialized (
    select v.recipient as friend_id,v.version,v.connected,row_number() over (order by v.recipient) as position,
      sum((select count(*) from wn_private.passport_stamps where sender=u and recipient=v.recipient)
        + (select count(*) from wn_private.passport_stamps where sender=v.recipient and recipient=u))
        over (order by v.recipient) as stamps
    from wn_private.passport_versions v
    join public.wn_profiles p on p.id=v.recipient and p.deleting_at is null
    where v.sender=u and (p_after is null or v.recipient>p_after) and wn_private.are_friends(u,v.recipient)
  )
  select jsonb_build_object(
    'more',exists(select from friends where stamps>1000 or position>125),
    'passports',coalesce(jsonb_agg(jsonb_build_object('friend_id',f.friend_id,'version',f.version,
      'sent',coalesce((select jsonb_agg(wn_private.passport_stamp_json(s,true) order by s.id)
        from wn_private.passport_stamps s where s.sender=u and s.recipient=f.friend_id),'[]'),
      'received',coalesce((select jsonb_agg(wn_private.passport_stamp_json(s,false) order by s.id)
        from wn_private.passport_stamps s where s.sender=f.friend_id and s.recipient=u),'[]')
    ) || case when f.connected then jsonb_build_object(
      'mine',wn_private.passport_summary(u),'theirs',wn_private.passport_summary(f.friend_id))
      else '{}'::jsonb end order by f.friend_id),'[]')
  ) into result from friends f where f.stamps<=1000 and f.position<=125;
  return result;
end $$;

notify pgrst, 'reload schema';
commit;
