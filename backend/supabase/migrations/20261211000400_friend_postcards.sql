begin;

-- A postcard grants a single friend access to an immutable, structured
-- selection. There is no recipient access to the visit, journal or photo tables.
create table wn_private.friend_postcards (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null,
  recipient uuid not null,
  visit_id uuid not null,
  country_id text not null references public.wn_countries(id),
  travel_year integer,
  styles text[] not null check (
    cardinality(styles)<=8 and styles <@ array['Food','Music','History','Art','Nature','Beach','Cities','Adventure']
  ),
  shared_at timestamptz not null default now(),
  user_low uuid generated always as (least(sender,recipient)) stored,
  user_high uuid generated always as (greatest(sender,recipient)) stored,
  foreign key (user_low,user_high) references public.wn_friendships(user_low,user_high) on delete cascade,
  foreign key (sender,visit_id) references public.travel_visits(owner_id,id) on delete cascade,
  unique(sender,visit_id,recipient),
  check (sender<>recipient)
);
create index postcard_inbox on wn_private.friend_postcards(recipient,shared_at desc);
create index postcard_pair on wn_private.friend_postcards(user_low,user_high);
alter table wn_private.friend_postcards enable row level security;
revoke all on wn_private.friend_postcards from public,anon,authenticated,service_role;

-- Unfriending and blocking permanently drop grants through the friendship FK.
-- An opt-out, restriction, or deleted visit also requires a new explicit send.
create function wn_private.revoke_linked_postcards() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='wn_profiles' then
    delete from wn_private.friend_postcards where sender=old.id;
  elsif tg_table_name='profile_moderation' then
    -- Restriction hides the friendship in both mailboxes. Revoke both ways
    -- so restoring the account cannot reopen a now-invisible grant.
    delete from wn_private.friend_postcards where sender=new.user_id or recipient=new.user_id;
  else
    delete from wn_private.friend_postcards where sender=old.owner_id and visit_id=old.id;
  end if;
  return new;
end $$;
create trigger revoke_postcards_on_optout after update on public.wn_profiles
  for each row when (old.share_exploration and not new.share_exploration)
  execute function wn_private.revoke_linked_postcards();
create trigger revoke_postcards_on_restriction after update of restricted_at on wn_private.profile_moderation
  for each row when (old.restricted_at is null and new.restricted_at is not null)
  execute function wn_private.revoke_linked_postcards();
create trigger revoke_postcards_on_delete after update on public.travel_visits
  for each row when (new.deleted or new.country_id is distinct from old.country_id)
  execute function wn_private.revoke_linked_postcards();

create function wn_private.send_postcard(
  p_owner uuid,p_friend uuid,p_visit uuid,p_country text,p_year integer,p_styles text[]
) returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner); trip jsonb; prior wn_private.friend_postcards;
begin
  perform wn_private.consume_rate(u,'send_postcard',30,interval '1 day');
  if p_friend is null or p_friend=u then raise exception 'Select a friend.' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(least(u,p_friend)::text||greatest(u,p_friend)::text,1));
  perform 1 from public.wn_profiles where id in (u,p_friend) order by id for share;
  if not wn_private.are_friends(u,p_friend) or not exists (
    select 1 from public.wn_profiles where id=u and share_exploration and deleting_at is null
  ) or not exists (
    select 1 from public.wn_profiles where id=p_friend and deleting_at is null
  ) then raise exception 'Sharing unavailable.' using errcode='42501'; end if;
  select payload into trip from public.travel_visits
    where owner_id=u and id=p_visit and country_id=p_country and not deleted for share;
  if not found or (p_year is not null and p_year is distinct from (trip->>'year')::integer)
     or p_styles is null or coalesce(array_ndims(p_styles),1)<>1 or cardinality(p_styles)>8
     or cardinality(p_styles)<>(select count(distinct style) from unnest(p_styles) style)
     or not ((trip->'styles') @> to_jsonb(p_styles))
  then raise exception 'Check the selected details.' using errcode='22023'; end if;
  select * into prior from wn_private.friend_postcards where sender=u and visit_id=p_visit and recipient=p_friend;
  if found then
    if prior.travel_year is distinct from p_year or prior.styles<>p_styles then
      raise exception 'Revoke the previous card first.' using errcode='PT409';
    end if;
  else
    if (select count(*) from wn_private.friend_postcards where sender=u)>=500 then
      raise exception 'Revoke an older card first.' using errcode='PT429';
    end if;
    insert into wn_private.friend_postcards(sender,recipient,visit_id,country_id,travel_year,styles)
      values(u,p_friend,p_visit,p_country,p_year,p_styles);
  end if;
  return '{"ok":true}';
end $$;

create function wn_private.friend_postcards(p_owner uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner); result jsonb;
begin
  perform wn_private.consume_rate(u,'read_postcards',360,interval '1 hour');
  -- Keep every sent grant accessible for revocation. Bound the received feed.
  with candidates as (
    select * from wn_private.friend_postcards where sender=u
    union all
    (select * from wn_private.friend_postcards where recipient=u order by shared_at desc,id limit 100)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',c.id,'sent',c.sender=u,'country_id',c.country_id,'year',c.travel_year,'styles',c.styles,
    'name',case when c.sender=u then recipient_profile.display_name else sender_profile.display_name end,
    'shared_at',extract(epoch from c.shared_at)
  ) order by c.shared_at desc,c.id),'[]') into result from candidates c
    join public.wn_profiles sender_profile on sender_profile.id=c.sender
    join public.wn_profiles recipient_profile on recipient_profile.id=c.recipient
    where sender_profile.deleting_at is null and sender_profile.share_exploration
      and recipient_profile.deleting_at is null and wn_private.are_friends(c.sender,c.recipient);
  return result;
end $$;

create function wn_private.revoke_postcard(p_owner uuid,p_card uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner);
begin
  delete from wn_private.friend_postcards where id=p_card and sender=u;
  if not found then raise exception 'Postcard unavailable.' using errcode='42501'; end if;
  return '{"ok":true}';
end $$;

create function public.send_postcard(p_owner uuid,p_friend uuid,p_visit uuid,p_country text,p_year integer,p_styles text[])
returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.send_postcard(p_owner,p_friend,p_visit,p_country,p_year,p_styles)
$$;
create function public.friend_postcards(p_owner uuid) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.friend_postcards(p_owner) $$;
create function public.revoke_postcard(p_owner uuid,p_card uuid) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.revoke_postcard(p_owner,p_card) $$;

alter function wn_private.export_my_data() rename to export_before_postcards;
revoke all on function wn_private.export_before_postcards() from public,anon,authenticated;
create function wn_private.export_my_data() returns jsonb language sql security definer set search_path='' as $$
  select wn_private.export_before_postcards() || jsonb_build_object('sent_postcards',
    coalesce((select jsonb_agg(to_jsonb(c)-'sender'-'user_low'-'user_high')
      from wn_private.friend_postcards c where sender=wn_private.require_user()),'[]'))
$$;
create or replace function public.export_my_data() returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.export_my_data()
$$;

revoke all on function wn_private.revoke_linked_postcards() from public,anon,authenticated,service_role;
revoke all on function wn_private.export_my_data(),wn_private.send_postcard(uuid,uuid,uuid,text,integer,text[]),
  public.send_postcard(uuid,uuid,uuid,text,integer,text[]),wn_private.friend_postcards(uuid),public.friend_postcards(uuid),
  wn_private.revoke_postcard(uuid,uuid),public.revoke_postcard(uuid,uuid) from public,anon,authenticated;
grant execute on function wn_private.export_my_data(),wn_private.send_postcard(uuid,uuid,uuid,text,integer,text[]),
  public.send_postcard(uuid,uuid,uuid,text,integer,text[]),wn_private.friend_postcards(uuid),public.friend_postcards(uuid),
  wn_private.revoke_postcard(uuid,uuid),public.revoke_postcard(uuid,uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
