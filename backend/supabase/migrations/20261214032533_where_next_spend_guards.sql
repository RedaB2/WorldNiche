begin;

-- An unknown cost, including an old deployment's charge, keeps the full hold.
-- Count all input at Luna's most expensive standard cache-write rate. Round
-- once, up to a whole microdollar. Only verified completions reduce the hold.
alter table wn_private.where_next_charges
  add column reservation_id uuid primary key default gen_random_uuid(),
  add column input_tokens integer check (input_tokens between 1 and 10000),
  add column output_tokens integer check (output_tokens between 1 and 96),
  add constraint usage_pair check ((input_tokens is null) = (output_tokens is null)),
  add column cost_microusd integer generated always as (
    coalesce((input_tokens + 2 * output_tokens + 3) / 4, 3000)
  ) stored;
create index where_next_charges_owner on wn_private.where_next_charges(owner_id,charged_at);

-- Like the full fingerprint, this digest is scoped to one consent version.
-- Clear it even when the existing retention job expires the shortlist.
alter table wn_private.where_next add column rank_hash text check (rank_hash ~ '^[0-9a-f]{64}$');
create function wn_private.clear_where_next_rank() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  new.rank_hash := null;
  return new;
end $$;
revoke all on function wn_private.clear_where_next_rank() from public,anon,authenticated,service_role;
create trigger clear_where_next_rank before update on wn_private.where_next
  for each row when (new.fingerprint is null and new.rank_hash is not null)
  execute function wn_private.clear_where_next_rank();

-- Continue to allow status and withdrawal during a refresh burst.
create or replace function wn_private.where_next_access(p_owner uuid,p_action text,p_version uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  u uuid := wn_private.require_user();
  state wn_private.where_next;
begin
  if u is distinct from p_owner or p_action is null or p_action not in ('status','enable','disable','refresh')
    then raise exception 'Unavailable.' using errcode='42501'; end if;
  if p_action = 'refresh' then
    perform wn_private.consume_rate(u,'where_next_refresh',8,interval '1 minute');
  end if;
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

-- Defaulted trailing arguments keep the six-argument Edge request working.
-- Replace both signatures atomically so there is no alternate reservation path.
drop function public.where_next_cache(uuid,uuid,uuid,text,uuid,text[]);
drop function wn_private.where_next_cache(uuid,uuid,uuid,text,uuid,text[]);

-- Only Edge can reserve a call or complete the exact reservation once.
-- Check the live session, owner, deletion and consent again at both boundaries.
create function wn_private.where_next_cache(p_owner uuid,p_session uuid,p_version uuid,p_hash text,
  p_claim uuid,p_countries text[],p_usage jsonb,p_rank_hash text) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  state wn_private.where_next;
  instant timestamptz;
  limits record;
  reason text;
  retry_at timestamptz;
  rerank boolean;
  hold_microusd constant integer := 3000;
  budget_microusd constant integer := 15000;
begin
  if p_hash is null or p_hash !~ '^[0-9a-f]{64}$'
     or p_rank_hash !~ '^[0-9a-f]{64}$' or (p_claim is null) <> (p_countries is null)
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
    if (p_usage->>'input_tokens') ~ '^[1-9][0-9]{0,4}$' and (p_usage->>'output_tokens') ~ '^[1-9][0-9]?$' then
      update wn_private.where_next_charges set input_tokens=(p_usage->>'input_tokens')::int,
        output_tokens=(p_usage->>'output_tokens')::int
      where reservation_id=p_claim and owner_id=p_owner
        and (p_usage->>'input_tokens')::int <= 10000 and (p_usage->>'output_tokens')::int <= 96;
    end if;
    update wn_private.where_next set claim=null,countries=p_countries,expires_at=clock_timestamp()+interval '168 hours'
      where owner_id=p_owner returning * into state;
  elsif state.fingerprint is distinct from p_hash or state.expires_at <= clock_timestamp() or state.countries is null then
    -- A completed list can be replaced immediately after a ranking edit.
    -- Never bypass the account or global caps, or retry a failed call early.
    rerank := state.countries is not null and state.expires_at > clock_timestamp()
      and state.rank_hash is not null and p_rank_hash is not null and state.rank_hash <> p_rank_hash;
    if state.fingerprint is distinct from p_hash then
      update wn_private.where_next set fingerprint=null,claim=null,countries=null,expires_at=null where owner_id=p_owner;
    end if;

    -- Serialize the decision and hold across all Edge workers. The lock is
    -- released before the network request. Reconciliation only reduces cost.
    perform pg_advisory_xact_lock(hashtextextended('where-next-provider',0));
    instant := clock_timestamp();
    select count(*) as total, min(charged_at) as oldest, coalesce(sum(cost_microusd),0) as spend,
      count(*) filter (where owner_id=p_owner) as personal,
      min(charged_at) filter (where owner_id=p_owner) as first_call,
      max(charged_at) filter (where owner_id=p_owner) as last_call,
      count(*) filter (where charged_at>instant-interval '1 minute') as burst,
      min(charged_at) filter (where charged_at>instant-interval '1 minute') as burst_start
    into limits from wn_private.where_next_charges where charged_at>instant-interval '24 hours';

    if limits.personal >= 2 then
      reason := 'account_day';
      retry_at := limits.first_call+interval '24 hours';
    elsif not rerank and limits.last_call > instant-interval '10 minutes' then
      reason := 'cooldown';
      retry_at := limits.last_call+interval '10 minutes';
    elsif limits.total >= 20 then
      reason := 'global_day';
      retry_at := limits.oldest+interval '24 hours';
    elsif limits.burst >= 5 then
      reason := 'global_burst';
      retry_at := limits.burst_start+interval '1 minute';
    elsif limits.spend + hold_microusd > budget_microusd then
      reason := 'budget';
      retry_at := limits.oldest+interval '24 hours';
    end if;
    if reason is not null then
      return jsonb_build_object('status','deferred','reason',reason,
        'retryAfter',greatest(1,ceil(extract(epoch from retry_at-instant))));
    end if;

    insert into wn_private.where_next_charges(owner_id,charged_at) values (p_owner,instant)
      returning reservation_id into state.claim;
    update wn_private.where_next set fingerprint=p_hash,rank_hash=p_rank_hash,claim=state.claim,countries=null,
      expires_at=instant+interval '1 minute' where owner_id=p_owner;
    return jsonb_build_object('status','reserved','claim',state.claim);
  end if;
  return jsonb_build_object('status','ready','countries',state.countries,
    'expiresAt',floor(extract(epoch from state.expires_at)));
end $$;

create function public.where_next_cache(p_owner uuid,p_session uuid,p_version uuid,p_hash text,
  p_claim uuid,p_countries text[],p_usage jsonb default null,p_rank_hash text default null)
returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.where_next_cache(p_owner,p_session,p_version,p_hash,p_claim,p_countries,p_usage,p_rank_hash)
$$;
revoke all on function wn_private.where_next_cache(uuid,uuid,uuid,text,uuid,text[],jsonb,text),
  public.where_next_cache(uuid,uuid,uuid,text,uuid,text[],jsonb,text) from public,anon,authenticated,service_role;
grant execute on function wn_private.where_next_cache(uuid,uuid,uuid,text,uuid,text[],jsonb,text),
  public.where_next_cache(uuid,uuid,uuid,text,uuid,text[],jsonb,text) to service_role;

notify pgrst, 'reload schema';
commit;
