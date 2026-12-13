begin;

-- One private grant and at most one shortlist. The quiz and trip inputs never
-- enter the database. A new grant or a withdrawal invalidates every prior grant.
create table wn_private.where_next (
  owner_id uuid primary key references public.wn_profiles(id) on delete cascade,
  version uuid not null default gen_random_uuid(),
  enabled_at timestamptz,
  fingerprint text check (fingerprint ~ '^[0-9a-f]{64}$'),
  claim uuid,
  countries text[] check (cardinality(countries) between 1 and 8),
  expires_at timestamptz,
  check (enabled_at is not null or fingerprint is null),
  check ((fingerprint is null) = (expires_at is null)),
  check (num_nonnulls(claim,countries) = num_nonnulls(fingerprint))
);

-- A withdrawal does not refund spend. Deletion detaches the account but keeps
-- its anonymous charge in the global rolling limit.
create table wn_private.where_next_charges (
  owner_id uuid references public.wn_profiles(id) on delete set null,
  charged_at timestamptz not null
);
alter table wn_private.where_next enable row level security;
alter table wn_private.where_next_charges enable row level security;
revoke all on wn_private.where_next,wn_private.where_next_charges from public,anon,authenticated,service_role;

create function wn_private.where_next_access(p_owner uuid,p_action text,p_version uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  u uuid := wn_private.require_user();
  state wn_private.where_next;
begin
  if u is distinct from p_owner or p_action is null or p_action not in ('status','enable','disable','refresh')
    then raise exception 'Unavailable.' using errcode='42501'; end if;
  if p_action <> 'disable' then
    perform wn_private.consume_rate(u,'where_next',120,interval '1 hour');
  end if;
  perform 1 from public.wn_profiles where id=u and deleting_at is null for share;
  if not found then raise exception 'Unavailable.' using errcode='42501'; end if;

  insert into wn_private.where_next(owner_id) values (u) on conflict do nothing;
  select * into state from wn_private.where_next where owner_id=u for update;
  if p_action in ('enable','refresh') and state.version is distinct from p_version
     or (p_action='refresh' and state.enabled_at is null) then return '{"status":"stale"}'; end if;
  if p_action in ('enable','disable') then
    update wn_private.where_next set version=gen_random_uuid(),
      enabled_at=case when p_action='enable' then clock_timestamp() end,
      fingerprint=null,claim=null,countries=null,expires_at=null
    where owner_id=u returning * into state;
  end if;
  return jsonb_build_object('owner',u,'version',state.version,'enabled',state.enabled_at is not null,
    'session',case when p_action='refresh' then auth.jwt()->>'session_id' end);
end $$;

-- Only Edge can reserve a call or complete the exact reservation once.
-- Check the live session, owner, deletion and consent again at both boundaries.
create function wn_private.where_next_cache(p_owner uuid,p_session uuid,p_version uuid,p_hash text,
  p_claim uuid,p_countries text[]) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  state wn_private.where_next;
  instant timestamptz;
begin
  if p_hash is null or p_hash !~ '^[0-9a-f]{64}$' or (p_claim is null) <> (p_countries is null)
    then raise exception 'Invalid request.' using errcode='22023'; end if;
  perform 1 from public.wn_profiles where id=p_owner and deleting_at is null for share;
  if not found then return '{"status":"stale"}'; end if;
  select * into state from wn_private.where_next where owner_id=p_owner for update;
  if not found or state.enabled_at is null or state.version is distinct from p_version
     or not exists (select from auth.sessions s join auth.users u on u.id=s.user_id
       where s.user_id=p_owner and s.id=p_session and u.email_confirmed_at is not null)
    then return '{"status":"stale"}'; end if;

  if p_claim is not null then
    if state.claim is distinct from p_claim or state.fingerprint is distinct from p_hash
       or state.expires_at <= clock_timestamp() then return '{"status":"deferred"}'; end if;
    if array_ndims(p_countries) is distinct from 1 or cardinality(p_countries) not between 1 and 8
       or (select count(*) from public.wn_countries where id=any(p_countries)) <> cardinality(p_countries)
      then raise exception 'Invalid shortlist.' using errcode='22023'; end if;
    update wn_private.where_next set claim=null,countries=p_countries,expires_at=clock_timestamp()+interval '168 hours'
      where owner_id=p_owner returning * into state;
  elsif state.fingerprint is distinct from p_hash or state.expires_at <= clock_timestamp() or state.countries is null then
    if state.fingerprint is distinct from p_hash then
      -- Different answers supersede an in-flight refresh even during cooldown.
      update wn_private.where_next set fingerprint=null,claim=null,countries=null,expires_at=null where owner_id=p_owner;
    end if;
    -- Serialize only short reservation transactions across accounts. No lock
    -- is held during the provider request. Failed calls also consume a slot.
    perform pg_advisory_xact_lock(hashtextextended('where-next-provider',0));
    instant := clock_timestamp();
    if (select count(*) >= 20 or count(*) filter(where owner_id=p_owner) >= 2
        or count(*) filter(where owner_id=p_owner and charged_at>instant-interval '10 minutes') > 0
        from wn_private.where_next_charges where charged_at>instant-interval '24 hours')
      then return '{"status":"deferred"}'; end if;
    insert into wn_private.where_next_charges(owner_id,charged_at) values (p_owner,instant);
    update wn_private.where_next set fingerprint=p_hash,claim=gen_random_uuid(),countries=null,
      expires_at=instant+interval '1 minute' where owner_id=p_owner returning * into state;
    return jsonb_build_object('status','reserved','claim',state.claim);
  end if;
  return jsonb_build_object('status','ready','countries',state.countries,
    'expiresAt',floor(extract(epoch from state.expires_at)));
end $$;

create function public.where_next_access(p_owner uuid,p_action text,p_version uuid)
returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.where_next_access(p_owner,p_action,p_version)
$$;
create function public.where_next_cache(p_owner uuid,p_session uuid,p_version uuid,p_hash text,
  p_claim uuid,p_countries text[]) returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.where_next_cache(p_owner,p_session,p_version,p_hash,p_claim,p_countries)
$$;

alter function wn_private.export_my_data() rename to export_before_where_next;
revoke all on function wn_private.export_before_where_next() from public,anon,authenticated,service_role;
create function wn_private.export_my_data() returns jsonb language sql security definer set search_path='' as $$
  select wn_private.export_before_where_next() || jsonb_build_object('where_next',
    (select jsonb_build_object('enabled_at',enabled_at,
      'countries',case when expires_at > now() then countries end,
      'expires_at',case when countries is not null and expires_at > now() then expires_at end)
     from wn_private.where_next where owner_id=wn_private.require_user()))
$$;
create or replace function public.export_my_data() returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.export_my_data()
$$;

revoke all on function wn_private.where_next_access(uuid,text,uuid),public.where_next_access(uuid,text,uuid),
  wn_private.where_next_cache(uuid,uuid,uuid,text,uuid,text[]),public.where_next_cache(uuid,uuid,uuid,text,uuid,text[]),
  wn_private.export_my_data() from public,anon,authenticated,service_role;
grant execute on function wn_private.where_next_access(uuid,text,uuid),public.where_next_access(uuid,text,uuid),
  wn_private.export_my_data() to authenticated;
grant execute on function wn_private.where_next_cache(uuid,uuid,uuid,text,uuid,text[]),
  public.where_next_cache(uuid,uuid,uuid,text,uuid,text[]) to service_role;

notify pgrst, 'reload schema';
commit;
