begin;

-- Keep the original client contract, but retire its social projection of reading.
-- The owner's preference still controls postcards and quiz standings.
alter policy explorations_read on public.wn_explorations using (user_id=wn_private.active_user());
-- Before enabling the legacy quiz/postcard preference, clients must confirm
-- that the server no longer publishes reads. No friend profile is required.
create function public.supports_private_reading() returns boolean
language sql security invoker set search_path='' as $$ select wn_private.active_user() is not null $$;
revoke all on function public.supports_private_reading() from public,anon,authenticated,service_role;
grant execute on function public.supports_private_reading() to authenticated;

create or replace function wn_private.list_friends() returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.require_user(); result jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'display_name',p.display_name,'avatar',p.avatar,'avatar_path',p.avatar_path,
    'share_exploration',false,'country_ids','[]'::jsonb,'explored_count',0,'connected_at',f.created_at
  ) order by p.display_name,p.id),'[]') into result
  from public.wn_friendships f
  join public.wn_profiles p on p.id=case when f.user_low=u then f.user_high else f.user_low end
  where u in (f.user_low,f.user_high) and wn_private.are_friends(u,p.id) and p.deleting_at is null;
  return result;
end $$;

-- One independent write version per direction. An old request cannot publish
-- after revocation or reconnection. A version says nothing about other friends.
create table wn_private.passport_versions (
  sender uuid not null,
  recipient uuid not null,
  version uuid not null default gen_random_uuid(),
  primary key (sender,recipient),
  user_low uuid generated always as (least(sender,recipient)) stored,
  user_high uuid generated always as (greatest(sender,recipient)) stored,
  foreign key (user_low,user_high) references public.wn_friendships(user_low,user_high) on delete cascade
);
create index passport_version_pair on wn_private.passport_versions(user_low,user_high);
create index passport_version_inbox on wn_private.passport_versions(recipient);
alter table wn_private.passport_versions enable row level security;
revoke all on wn_private.passport_versions from public,anon,authenticated,service_role;

create function wn_private.start_passports() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  insert into wn_private.passport_versions(sender,recipient)
    values(new.user_low,new.user_high),(new.user_high,new.user_low);
  return new;
end $$;
create trigger start_passports after insert on public.wn_friendships
  for each row execute function wn_private.start_passports();
insert into wn_private.passport_versions(sender,recipient)
  select user_low,user_high from public.wn_friendships
  union all select user_high,user_low from public.wn_friendships;

-- Immutable, structured selections only. No free text, photos, or exact dates.
create table wn_private.passport_stamps (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null,
  recipient uuid not null,
  visit_id uuid not null,
  country_id text not null references public.wn_countries(id),
  travel_year integer check (travel_year between 1 and 9999),
  travel_month integer check (travel_month is null or (travel_year is not null and travel_month between 1 and 12)),
  styles text[] not null check (
    cardinality(styles)<=8 and styles <@ array['Food','Music','History','Art','Nature','Beach','Cities','Adventure']
  ),
  foreign key (sender,recipient) references wn_private.passport_versions(sender,recipient) on delete cascade,
  foreign key (sender,visit_id) references public.travel_visits(owner_id,id) on delete cascade,
  unique (sender,recipient,visit_id)
);
create index passport_stamp_inbox on wn_private.passport_stamps(recipient);
alter table wn_private.passport_stamps enable row level security;
revoke all on wn_private.passport_stamps from public,anon,authenticated,service_role;

-- A block or removal cascades through the friendship. Soft deletes and
-- moderation also permanently close access, in both directions for an account.
create function wn_private.clear_passport_stamps() returns trigger
language plpgsql security definer set search_path='' as $$
declare subject uuid;
begin
  if tg_table_name='travel_visits' then
    delete from wn_private.passport_stamps where sender=old.owner_id and visit_id=old.id;
  else
    if tg_table_name='profile_moderation' then subject:=new.user_id; else subject:=new.id; end if;
    update wn_private.passport_versions set version=gen_random_uuid() where subject in (sender,recipient);
    delete from wn_private.passport_stamps where subject in (sender,recipient);
  end if;
  return new;
end $$;
create trigger clear_passport_on_delete after update on public.travel_visits
  for each row when (new.deleted or new.country_id is distinct from old.country_id)
  execute function wn_private.clear_passport_stamps();
create trigger clear_passports_on_restriction after update of restricted_at on wn_private.profile_moderation
  for each row when (old.restricted_at is null and new.restricted_at is not null)
  execute function wn_private.clear_passport_stamps();
create trigger clear_passports_on_account_delete after update of deleting_at on public.wn_profiles
  for each row when (old.deleting_at is null and new.deleting_at is not null)
  execute function wn_private.clear_passport_stamps();

create function wn_private.share_passport_visit(
  p_owner uuid,p_friend uuid,p_version uuid,p_visit uuid,p_country text,
  p_year integer,p_month integer,p_styles text[]
) returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.require_sharing_user(); trip_year integer; trip_month integer; trip_styles jsonb;
begin
  if p_owner is distinct from u or p_friend is null or p_friend=u then
    raise exception 'Sharing unavailable.' using errcode='42501';
  end if;
  perform wn_private.consume_rate(u,'share_passport',30,interval '1 day');
  perform pg_advisory_xact_lock(hashtextextended(least(u,p_friend)::text||greatest(u,p_friend)::text,1));
  perform 1 from public.wn_profiles where id in (u,p_friend) order by id for share;
  if not wn_private.are_friends(u,p_friend) or exists (
    select from public.wn_profiles where id in (u,p_friend) and deleting_at is not null
  ) then raise exception 'Sharing unavailable.' using errcode='42501'; end if;

  update wn_private.passport_versions set version=gen_random_uuid()
    where sender=u and recipient=p_friend and version=p_version;
  if not found or exists (
    select from wn_private.passport_stamps where sender=u and recipient=p_friend and visit_id=p_visit
  ) then raise exception 'Refresh your passport.' using errcode='PT409'; end if;
  if (select count(*) from wn_private.passport_stamps where sender=u)>=500 then
    raise exception 'Unshare an older visit first.' using errcode='PT429';
  end if;

  select (payload->>'year')::integer,(payload->>'month')::integer,payload->'styles'
    into trip_year,trip_month,trip_styles from public.travel_visits
    where owner_id=u and id=p_visit and country_id=p_country and not deleted for share;
  if not found or (p_year is not null and p_year is distinct from trip_year)
     or (p_month is not null and (p_year is null or p_month is distinct from trip_month))
     or p_styles is null or coalesce(array_ndims(p_styles),1)<>1 or cardinality(p_styles)>8
     or cardinality(p_styles)<>(select count(distinct style) from unnest(p_styles) style)
     or not (trip_styles @> to_jsonb(p_styles))
     or not (p_styles <@ array['Food','Music','History','Art','Nature','Beach','Cities','Adventure'])
  then raise exception 'Check the selected visit details.' using errcode='22023'; end if;

  insert into wn_private.passport_stamps(sender,recipient,visit_id,country_id,travel_year,travel_month,styles)
    values(u,p_friend,p_visit,p_country,p_year,p_month,p_styles);
  return '{"ok":true}';
end $$;

create function wn_private.revoke_passport_visit(p_owner uuid,p_stamp uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner);
begin
  update wn_private.passport_versions set version=gen_random_uuid() where sender=u and recipient=(
    select recipient from wn_private.passport_stamps where sender=u and id=p_stamp
  );
  delete from wn_private.passport_stamps where sender=u and id=p_stamp;
  if not found then raise exception 'Stamp unavailable.' using errcode='42501'; end if;
  return '{"ok":true}';
end $$;

-- The recipient does not receive the source visit ID, even for a repeated trip.
create function wn_private.passport_stamp_json(s wn_private.passport_stamps, sent boolean)
returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object('id',s.id,'country_id',s.country_id,'year',s.travel_year,
    'month',s.travel_month,'styles',s.styles)
    || case when sent then jsonb_build_object('visit_id',s.visit_id) else '{}'::jsonb end
$$;

create function wn_private.friend_passports(p_owner uuid,p_after uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.require_sharing_user(); result jsonb;
begin
  if p_owner is distinct from u then raise exception 'Account changed.' using errcode='42501'; end if;
  perform wn_private.consume_rate(u,'read_passports',360,interval '1 hour');
  -- Stay below the app's 2 MB response limit. Never split a friend's totals
  -- across pages. Each side can have at most 500 outgoing grants.
  with friends as materialized (
    select v.recipient as friend_id,v.version,
      sum((select count(*) from wn_private.passport_stamps where sender=u and recipient=v.recipient)
        + (select count(*) from wn_private.passport_stamps where sender=v.recipient and recipient=u))
        over (order by v.recipient) as stamps
    from wn_private.passport_versions v
    join public.wn_profiles p on p.id=v.recipient and p.deleting_at is null
    where v.sender=u and (p_after is null or v.recipient>p_after) and wn_private.are_friends(u,v.recipient)
  )
  select jsonb_build_object(
    'more',exists(select from friends where stamps>1000),
    'passports',coalesce(jsonb_agg(jsonb_build_object('friend_id',f.friend_id,'version',f.version,
      'sent',coalesce((select jsonb_agg(wn_private.passport_stamp_json(s,true) order by s.id)
        from wn_private.passport_stamps s where s.sender=u and s.recipient=f.friend_id),'[]'),
      'received',coalesce((select jsonb_agg(wn_private.passport_stamp_json(s,false) order by s.id)
        from wn_private.passport_stamps s where s.sender=f.friend_id and s.recipient=u),'[]')
    ) order by f.friend_id),'[]')
  ) into result from friends f where f.stamps<=1000;
  return result;
end $$;

create function public.friend_passports(p_owner uuid,p_after uuid default null)
returns jsonb language sql security invoker set search_path='' as $$ select wn_private.friend_passports(p_owner,p_after) $$;
create function public.share_passport_visit(
  p_owner uuid,p_friend uuid,p_version uuid,p_visit uuid,p_country text,
  p_year integer default null,p_month integer default null,p_styles text[] default '{}'
) returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.share_passport_visit(p_owner,p_friend,p_version,p_visit,p_country,p_year,p_month,p_styles)
$$;
create function public.revoke_passport_visit(p_owner uuid,p_stamp uuid)
returns jsonb language sql security invoker set search_path='' as $$ select wn_private.revoke_passport_visit(p_owner,p_stamp) $$;

-- Account exports include only the owner's own choices, never received stamps.
alter function wn_private.export_my_data() rename to export_before_passports;
revoke all on function wn_private.export_before_passports() from public,anon,authenticated;
create function wn_private.export_my_data() returns jsonb language sql security definer set search_path='' as $$
  select wn_private.export_before_passports() || jsonb_build_object('sent_passport_stamps',
    coalesce((select jsonb_agg(wn_private.passport_stamp_json(s,true)||jsonb_build_object('friend_id',s.recipient))
      from wn_private.passport_stamps s where sender=wn_private.require_user()),'[]'))
$$;
create or replace function public.export_my_data() returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.export_my_data()
$$;

revoke all on function wn_private.start_passports(),wn_private.clear_passport_stamps(),
  wn_private.passport_stamp_json(wn_private.passport_stamps,boolean) from public,anon,authenticated,service_role;
revoke all on function wn_private.export_my_data(),wn_private.friend_passports(uuid,uuid),public.friend_passports(uuid,uuid),
  wn_private.share_passport_visit(uuid,uuid,uuid,uuid,text,integer,integer,text[]),
  public.share_passport_visit(uuid,uuid,uuid,uuid,text,integer,integer,text[]),
  wn_private.revoke_passport_visit(uuid,uuid),public.revoke_passport_visit(uuid,uuid)
  from public,anon,authenticated;
grant execute on function wn_private.export_my_data(),wn_private.friend_passports(uuid,uuid),public.friend_passports(uuid,uuid),
  wn_private.share_passport_visit(uuid,uuid,uuid,uuid,text,integer,integer,text[]),
  public.share_passport_visit(uuid,uuid,uuid,uuid,text,integer,integer,text[]),
  wn_private.revoke_passport_visit(uuid,uuid),public.revoke_passport_visit(uuid,uuid)
  to authenticated;

notify pgrst, 'reload schema';
commit;
