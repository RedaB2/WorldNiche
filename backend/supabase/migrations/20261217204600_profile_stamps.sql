begin;

-- A private display choice, never a grant. Slots preserve the owner's order
-- independently of private rankings, visit dates and the order of travel.
create table wn_private.profile_stamp_slots (
  owner_id uuid not null references public.wn_profiles(id) on delete cascade,
  slot smallint not null check (slot in (1,2)),
  country_id text not null references public.wn_countries(id),
  primary key (owner_id,slot),
  unique (owner_id,country_id)
);
alter table wn_private.profile_stamp_slots enable row level security;
revoke all on wn_private.profile_stamp_slots from public,anon,authenticated,service_role;

-- Recheck the same live visits used by passport_summary on every read.
-- Only the owner RPCs, export and connected Passport projection use this.
create function wn_private.featured_stamps(p_user uuid) returns jsonb
language sql stable set search_path='' as $$
  select coalesce(jsonb_agg(s.country_id order by s.slot),'[]')
  from wn_private.profile_stamp_slots s
  where s.owner_id=p_user and exists (
    select from public.travel_visits v
    where v.owner_id=s.owner_id and v.country_id=s.country_id and not v.deleted)
$$;

create function wn_private.profile_stamps(p_owner uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner);
begin
  perform wn_private.consume_rate(u,'read_profile_stamps',360,interval '1 hour');
  return jsonb_build_object('featured',wn_private.featured_stamps(u));
end $$;

create function wn_private.set_profile_stamps(p_owner uuid,p_countries text[]) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner); selected text[];
begin
  if p_countries is null or cardinality(p_countries)>2 or array_ndims(p_countries)>1 then
    raise exception 'Choose up to two stamps.' using errcode='22023';
  end if;

  -- Use the same account and profile lock order as sync_travel_visits.
  -- After waiting for a concurrent deletion, validate against the new state.
  perform wn_private.consume_rate(u,'set_profile_stamps',30,interval '1 hour');
  perform 1 from public.wn_profiles where id=u and deleting_at is null for update;
  if not found or wn_private.active_user() is distinct from u then
    raise exception 'Account unavailable.' using errcode='42501';
  end if;
  if cardinality(p_countries)>0 then perform wn_private.require_sharing_user(); end if;

  -- Selecting from the catalog once rejects unknown, duplicate and null
  -- items, even when a country has multiple visits. Do not copy user text.
  selected:=array(
    select c.id from public.wn_countries c where c.id=any(p_countries)
      and exists(select from public.travel_visits v where v.owner_id=u and v.country_id=c.id and not v.deleted)
    order by array_position(p_countries,c.id)
  );
  if cardinality(selected)<>cardinality(p_countries) then
    raise exception 'Choose distinct stamps from your synced visits.' using errcode='22023';
  end if;

  delete from wn_private.profile_stamp_slots where owner_id=u;
  insert into wn_private.profile_stamp_slots(owner_id,slot,country_id)
    select u,position,country from unnest(selected) with ordinality as item(country,position);
  return jsonb_build_object('featured',wn_private.featured_stamps(u));
end $$;

create function public.profile_stamps(p_owner uuid) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.profile_stamps(p_owner) $$;
create function public.set_profile_stamps(p_owner uuid,p_countries text[]) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.set_profile_stamps(p_owner,p_countries) $$;

-- Deleting one of several visits retains the stamp. A later return cannot
-- reinstate a previous choice once the final visit was removed.
create function wn_private.remove_profile_stamps() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='travel_visits' then
    if tg_op='UPDATE' and old.country_id=new.country_id then return null; end if;
    delete from wn_private.profile_stamp_slots s where s.owner_id=old.owner_id and s.country_id=old.country_id
      and not exists(select from public.travel_visits v
        where v.owner_id=old.owner_id and v.country_id=old.country_id and not v.deleted);
  elsif tg_table_name='wn_profiles' then
    delete from wn_private.profile_stamp_slots where owner_id=new.id;
  else
    delete from wn_private.profile_stamp_slots where owner_id=new.user_id;
  end if;
  return null;
end $$;
create trigger remove_profile_stamp_on_last_visit after update of country_id,deleted or delete on public.travel_visits
  for each row when (old.country_id is not null) execute function wn_private.remove_profile_stamps();
create trigger remove_profile_stamps_on_deletion after update of deleting_at on public.wn_profiles
  for each row when (new.deleting_at is not null) execute function wn_private.remove_profile_stamps();
create trigger remove_profile_stamps_on_restriction after insert or update of restricted_at on wn_private.profile_moderation
  for each row when (new.restricted_at is not null) execute function wn_private.remove_profile_stamps();

-- friend_passports already gates this summary on an active connection.
-- Empty shelves retain the exact earlier response for existing clients.
create or replace function wn_private.passport_summary(p_user uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'countries',coalesce((select jsonb_agg(distinct country_id order by country_id)
      from public.travel_visits where owner_id=p_user and not deleted),'[]'),
    'explored_count',(select count(*) from public.wn_journal where user_id=p_user and last_explored_at is not null),
    'featured',nullif(wn_private.featured_stamps(p_user),'[]'::jsonb)))
$$;

alter function wn_private.export_my_data() rename to export_before_profile_stamps;
create function wn_private.export_my_data() returns jsonb language sql security definer set search_path='' as $$
  select wn_private.export_before_profile_stamps() ||
    jsonb_build_object('profile_stamps',wn_private.featured_stamps(wn_private.require_user()))
$$;
create or replace function public.export_my_data() returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.export_my_data()
$$;

revoke all on function wn_private.featured_stamps(uuid),wn_private.remove_profile_stamps(),
  wn_private.passport_summary(uuid),wn_private.export_before_profile_stamps()
  from public,anon,authenticated,service_role;
revoke all on function wn_private.export_my_data(),wn_private.profile_stamps(uuid),public.profile_stamps(uuid),
  wn_private.set_profile_stamps(uuid,text[]),public.set_profile_stamps(uuid,text[])
  from public,anon,authenticated,service_role;
grant execute on function wn_private.export_my_data(),wn_private.profile_stamps(uuid),public.profile_stamps(uuid),
  wn_private.set_profile_stamps(uuid,text[]),public.set_profile_stamps(uuid,text[]) to authenticated;

notify pgrst, 'reload schema';
commit;
