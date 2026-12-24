begin;

-- One star rating per traveler and country, sent only when the traveler sets
-- it in the app. Private visit ratings are never read here. The table is
-- separate from travel_reviews so installed 2.0 apps keep the exact response
-- they expect from country_reviews.
create table wn_private.country_stars (
  owner_id uuid not null references public.wn_profiles(id) on delete cascade,
  country_id text not null references public.wn_countries(id),
  rating smallint not null check (rating between 1 and 5),
  rated_at timestamptz not null default now(),
  primary key (owner_id,country_id)
);
alter table wn_private.country_stars enable row level security;
revoke all on wn_private.country_stars from public,anon,authenticated,service_role;

-- Null removes the traveler's contribution, including the stars of a review
-- published from an earlier version. Restricted accounts can still remove.
create function wn_private.rate_country(p_owner uuid,p_country text,p_rating integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner);
begin
  if p_rating not between 1 and 5 or not exists (select from public.wn_countries where id=p_country) then
    raise exception 'Choose one to five stars for a country.' using errcode='22023';
  end if;
  -- Same account and profile lock order as sync_travel_visits. A visit deleted
  -- on another device cannot leave a rating behind.
  begin
    perform wn_private.consume_rate(u,'rate_country_hour',240,interval '1 hour');
    perform wn_private.consume_rate(u,'rate_country_day',1000,interval '1 day');
  exception when raise_exception then raise exception 'Too many ratings.' using errcode='PT429'; end;
  perform 1 from public.wn_profiles where id=u and deleting_at is null for update;
  if not found then raise exception 'Account unavailable.' using errcode='42501'; end if;

  if p_rating is null then
    delete from wn_private.country_stars where owner_id=u and country_id=p_country;
    delete from wn_private.travel_reviews where owner_id=u and country_id=p_country;
    return '{"ok":true}';
  end if;
  if wn_private.community_restricted(u) then
    raise exception 'Sharing unavailable.' using errcode='42501';
  end if;
  -- The app syncs the visits first, and they carry the same stars. A rating
  -- they no longer show was changed or cleared since, perhaps on another
  -- device, so a late delivery cannot bring it back. Clearing always works.
  if not exists (select from public.travel_visits where owner_id=u and country_id=p_country and not deleted
      and payload->'rating'=to_jsonb(p_rating)) then
    raise exception 'Sync your visit first.' using errcode='42501';
  end if;
  insert into wn_private.country_stars(owner_id,country_id,rating) values (u,p_country,p_rating)
  on conflict (owner_id,country_id) do update set rating=excluded.rating,rated_at=clock_timestamp();
  return '{"ok":true}';
end $$;

-- Averages only, for countries with at least three travelers. The result is
-- the same for everyone, so blocking or reporting someone cannot reveal their
-- stars by changing it. A traveler counts once, with their latest rating.
create function wn_private.country_ratings(p_owner uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner); result jsonb;
begin
  perform wn_private.consume_rate(u,'country_ratings',240,interval '1 hour');
  with given as (
    select owner_id,country_id,rating::integer,rated_at as at from wn_private.country_stars
    union all
    select owner_id,country_id,rating,published_at from wn_private.travel_reviews where not hidden
  ), latest as (
    select distinct on (owner_id,country_id) owner_id,country_id,rating from given
    order by owner_id,country_id,at desc
  ), travelers as materialized (
    select p.id from public.wn_profiles p where p.deleting_at is null
      and exists (select from latest l where l.owner_id=p.id) and not wn_private.community_restricted(p.id)
  )
  select coalesce(jsonb_object_agg(country_id,jsonb_build_object('rating',average,'count',total)),'{}') into result
  from (select country_id,round(avg(rating),1) as average,count(*) as total
    from latest where owner_id in (select id from travelers)
    group by country_id having count(*)>=3) s;
  return result;
end $$;

-- Deleting one of several visits keeps the rating. Removing the last one,
-- or starting account deletion, removes it.
create function wn_private.remove_country_stars() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='wn_profiles' then
    delete from wn_private.country_stars where owner_id=new.id;
  else
    delete from wn_private.country_stars s where s.owner_id=old.owner_id and s.country_id=old.country_id
      and not exists (select from public.travel_visits v
        where v.owner_id=old.owner_id and v.country_id=old.country_id and not v.deleted);
  end if;
  return null;
end $$;
create trigger remove_country_stars_on_last_visit after update of country_id,deleted or delete on public.travel_visits
  for each row when (old.country_id is not null) execute function wn_private.remove_country_stars();
create trigger remove_country_stars_on_deletion after update of deleting_at on public.wn_profiles
  for each row when (new.deleting_at is not null) execute function wn_private.remove_country_stars();

create function public.rate_country(p_owner uuid,p_country text,p_rating integer) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.rate_country(p_owner,p_country,p_rating) $$;
create function public.country_ratings(p_owner uuid) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.country_ratings(p_owner) $$;

alter function wn_private.export_my_data() rename to export_before_country_stars;
create function wn_private.export_my_data() returns jsonb language sql security definer set search_path='' as $$
  select wn_private.export_before_country_stars() || jsonb_build_object('country_stars',
    coalesce((select jsonb_agg(to_jsonb(s)-'owner_id' order by s.country_id) from wn_private.country_stars s
      where s.owner_id=wn_private.require_user()),'[]'))
$$;
create or replace function public.export_my_data() returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.export_my_data()
$$;

revoke all on function wn_private.remove_country_stars(),wn_private.export_before_country_stars()
  from public,anon,authenticated,service_role;
revoke all on function wn_private.export_my_data(),wn_private.rate_country(uuid,text,integer),
  public.rate_country(uuid,text,integer),wn_private.country_ratings(uuid),public.country_ratings(uuid)
  from public,anon,authenticated,service_role;
grant execute on function wn_private.export_my_data(),wn_private.rate_country(uuid,text,integer),
  public.rate_country(uuid,text,integer),wn_private.country_ratings(uuid),public.country_ratings(uuid)
  to authenticated;

notify pgrst, 'reload schema';
commit;
