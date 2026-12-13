begin;

-- One contribution per traveler and country. Only the explicitly chosen review
-- fields may cross the boundary from an owner's private account to the feed.
create table wn_private.travel_reviews (
  owner_id uuid references public.wn_profiles(id) on delete cascade,
  country_id text references public.wn_countries(id),
  visit_id uuid not null,
  revision uuid not null unique default gen_random_uuid(),
  rating integer not null check (rating between 1 and 5),
  trip text not null check (trip in ('solo','couple','friends','family','work','other')),
  highlight text not null check (highlight in ('food','art','music','nature','history','people','beaches','cities')),
  budget integer check (budget between 1 and 3),
  travel_year integer,
  tip text check (length(tip) between 1 and 500),
  tip_status text check (tip_status in ('pending','approved','rejected')),
  published_at timestamptz not null default now(),
  hidden boolean not null default false,
  primary key (owner_id,country_id),
  foreign key (owner_id,visit_id) references public.travel_visits(owner_id,id) on delete cascade,
  check ((tip is null) = (tip_status is null))
);
create index travel_reviews_feed on wn_private.travel_reviews(country_id,published_at desc);
create index travel_reviews_queue on wn_private.travel_reviews(published_at) where tip_status='pending';

-- Preserve evidence for moderators across edits. Never include a private visit,
-- a reporter-visible account identifier, or unpublished text in the snapshot.
create table wn_private.travel_review_reports (
  reporter uuid references public.wn_profiles(id) on delete cascade,
  subject uuid not null references public.wn_profiles(id) on delete cascade,
  revision uuid not null,
  reason text not null check (reason in ('spam','abuse','misleading','other')),
  snapshot jsonb not null,
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  primary key (revision,reporter),
  check (reporter <> subject)
);
create index travel_reports_queue on wn_private.travel_review_reports(created_at) where resolved_at is null;
alter table wn_private.travel_reviews enable row level security;
alter table wn_private.travel_review_reports enable row level security;
revoke all on wn_private.travel_reviews,wn_private.travel_review_reports from public,anon,authenticated,service_role;

-- Review actions identify a contribution by revision. Keep the account pair
-- private while applying the same bidirectional block to social features.
create table wn_private.travel_review_blocks (
  blocker uuid references public.wn_profiles(id) on delete cascade,
  blocked uuid references public.wn_profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker,blocked),
  check (blocker <> blocked)
);
create index travel_review_blocks_subject on wn_private.travel_review_blocks(blocked);
alter table wn_private.travel_review_blocks enable row level security;
revoke all on wn_private.travel_review_blocks from public,anon,authenticated,service_role;

create or replace function wn_private.are_blocked(a uuid,b uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select from public.wn_blocks where (blocker=a and blocked=b) or (blocker=b and blocked=a))
      or exists(select from wn_private.travel_review_blocks where (blocker=a and blocked=b) or (blocker=b and blocked=a))
$$;
-- Friendship policies use are_friends. Only server functions need this lookup.
revoke all on function wn_private.are_blocked(uuid,uuid) from public,anon,authenticated;

-- Editing a private visit must never rewrite a public review. Remove the review
-- entirely if the linked trip is deleted or moves to a different country.
create function wn_private.unlink_travel_review() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  delete from wn_private.travel_reviews where owner_id=old.owner_id and visit_id=old.id;
  return new;
end $$;
create trigger unlink_travel_review after update on public.travel_visits
  for each row when (new.deleted or new.country_id is distinct from old.country_id)
  execute function wn_private.unlink_travel_review();

create function wn_private.travel_member(p_owner uuid) returns uuid
language plpgsql stable security definer set search_path='' as $$
declare u uuid:=wn_private.require_user();
begin
  if u is distinct from p_owner or not exists (
    select 1 from public.wn_profiles where id=u and deleting_at is null
  ) then raise exception 'Account unavailable.' using errcode='42501'; end if;
  return u;
end $$;

create function wn_private.review_json(r wn_private.travel_reviews) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object(
    'id',r.revision,'country_id',r.country_id,'rating',r.rating,'trip',r.trip,'highlight',r.highlight,
    'budget',r.budget,'travel_year',r.travel_year,'published_at',extract(epoch from r.published_at),
    'tip',case when r.tip_status='approved' then r.tip end
  )
$$;

create function wn_private.visible_reviews(u uuid, country text) returns setof wn_private.travel_reviews
language sql stable set search_path='' as $$
  select r.* from wn_private.travel_reviews r
  join public.wn_profiles p on p.id=r.owner_id and p.deleting_at is null
  where (country is null or r.country_id=country) and not r.hidden
    and not wn_private.community_restricted(u) and not wn_private.community_restricted(r.owner_id)
    and not wn_private.are_blocked(u,r.owner_id)
    and not exists (select 1 from wn_private.travel_review_reports t where t.revision=r.revision and t.reporter=u)
$$;

create function wn_private.country_reviews(p_owner uuid,p_country text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner); result jsonb;
begin
  if not exists (select 1 from public.wn_countries where id=p_country) then
    raise exception 'Unknown country.' using errcode='22023';
  end if;
  perform wn_private.consume_rate(u,'read_reviews',360,interval '1 hour');
  with visible as materialized (select * from wn_private.visible_reviews(u,p_country))
  select jsonb_build_object(
    'count',count(*),'rating',avg(rating),
    'reviews',coalesce((select jsonb_agg(wn_private.review_json(q) order by q.published_at desc,q.revision)
      from (select * from visible where owner_id<>u order by published_at desc,revision limit 50) q),'[]'),
    'mine',(select wn_private.review_json(r) || jsonb_build_object(
      'visit_id',r.visit_id,'tip',r.tip,'tip_status',r.tip_status,'hidden',r.hidden or wn_private.community_restricted(u))
      from wn_private.travel_reviews r where owner_id=u and country_id=p_country)
  ) into result from visible;
  return result;
end $$;

-- Never infer destinations or prices from private visits. Only use recent
-- voluntarily dated reviews and require three other travelers for each signal.
create function wn_private.review_signals(p_owner uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner); result jsonb;
begin
  perform wn_private.consume_rate(u,'review_signals',120,interval '1 hour');
  select coalesce(jsonb_object_agg(country_id,to_jsonb(s)-'country_id'),'{}') into result from (
    select country_id,count(*) as count,avg(rating) as rating,
      count(*) filter(where budget=1) as affordable,count(*) filter(where budget=2) as moderate,
      count(*) filter(where budget=3) as pricey
    from wn_private.visible_reviews(u,null)
    where owner_id<>u and published_at>now()-interval '2 years'
      and travel_year between extract(year from now() at time zone 'UTC')-1 and extract(year from now() at time zone 'UTC')
    group by country_id having count(*)>=3
  ) s;
  return result;
end $$;

create function wn_private.publish_country_review(
  p_owner uuid,p_country text,p_visit uuid,p_previous uuid,p_rating integer,p_trip text,
  p_highlight text,p_budget integer,p_year integer,p_tip text
) returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner); visit_year integer; prior uuid; tip_text text; on_hold boolean;
begin
  begin
    perform wn_private.consume_rate(u,'publish_review_hour',12,interval '1 hour');
    perform wn_private.consume_rate(u,'publish_review_day',30,interval '1 day');
  exception when raise_exception then raise exception 'Too many reviews.' using errcode='PT429'; end;
  perform 1 from public.wn_profiles where id=u and deleting_at is null for share;
  if not found or wn_private.community_restricted(u) then
    raise exception 'Sharing unavailable.' using errcode='42501';
  end if;
  select (payload->>'year')::integer into visit_year from public.travel_visits
    where owner_id=u and id=p_visit and country_id=p_country and not deleted for update;
  if not found or (p_year is not null and p_year is distinct from visit_year) then
    raise exception 'Sync your visit first.' using errcode='42501';
  end if;
  select revision,hidden into prior,on_hold from wn_private.travel_reviews where owner_id=u and country_id=p_country for update;
  if on_hold then raise exception 'Review in moderation.' using errcode='42501'; end if;
  if prior is distinct from p_previous then
    raise exception 'Review changed. Refresh before editing.' using errcode='PT409';
  end if;
  tip_text:=nullif(btrim(p_tip,E' \n\r\t'),'');
  if length(tip_text)>500 or wn_private.name_prefilter_rejects(replace(tip_text,E'\n',' ')) then
    raise exception 'Invalid tip.' using errcode='22023';
  end if;
  insert into wn_private.travel_reviews(owner_id,country_id,visit_id,rating,trip,highlight,budget,travel_year,tip,tip_status)
  values (u,p_country,p_visit,p_rating,p_trip,p_highlight,p_budget,p_year,tip_text,
    case when tip_text is not null then 'pending' end)
  on conflict(owner_id,country_id) do update set
    revision=excluded.revision,published_at=excluded.published_at,visit_id=excluded.visit_id,rating=excluded.rating,
    trip=excluded.trip,highlight=excluded.highlight,budget=excluded.budget,travel_year=excluded.travel_year,
    tip=excluded.tip,tip_status=excluded.tip_status;
  return '{"ok":true}';
end $$;

create function wn_private.review_action(p_owner uuid,p_revision uuid,p_action text,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.travel_member(p_owner); r wn_private.travel_reviews;
begin
  if p_action='delete' then
    delete from wn_private.travel_reviews where owner_id=u and revision=p_revision;
    if not found then raise exception 'Review unavailable.' using errcode='42501'; end if;
    return '{"ok":true}';
  end if;
  -- Follow the same account-before-content lock order as publication and quotas.
  perform pg_advisory_xact_lock(hashtextextended(u::text,0));
  select * into r from wn_private.travel_reviews where revision=p_revision and owner_id<>u and not hidden for update;
  if not found then raise exception 'Review unavailable.' using errcode='42501'; end if;
  if p_action in ('block','report_block') then
    -- Take the same pair lock as invitation redemption before either foreign key check.
    perform pg_advisory_xact_lock(hashtextextended(least(u,r.owner_id)::text||greatest(u,r.owner_id)::text,1));
  end if;
  if wn_private.are_blocked(u,r.owner_id) or wn_private.community_restricted(u)
    or wn_private.community_restricted(r.owner_id)
    or not exists (select 1 from public.wn_profiles where id=r.owner_id and deleting_at is null) then
    raise exception 'Review unavailable.' using errcode='42501';
  end if;
  if p_action in ('report','report_block') then
    perform wn_private.consume_rate(u,'report',10,interval '1 day');
    insert into wn_private.travel_review_reports(reporter,subject,revision,reason,snapshot)
      values(u,r.owner_id,r.revision,p_reason,wn_private.review_json(r)) on conflict do nothing;
    if (select count(*) from wn_private.travel_review_reports where revision=r.revision and resolved_at is null)>=3 then
      update wn_private.travel_reviews set hidden=true where revision=r.revision;
    end if;
    if p_action='report' then return '{"ok":true}'; end if;
  end if;
  if p_action in ('block','report_block') then
    perform wn_private.consume_rate(u,'block',100,interval '1 day');
    insert into wn_private.travel_review_blocks(blocker,blocked) values(u,r.owner_id) on conflict do nothing;
    delete from public.wn_friendships where user_low=least(u,r.owner_id) and user_high=greatest(u,r.owner_id);
    return '{"ok":true}';
  end if;
  raise exception 'Unknown action.' using errcode='22023';
end $$;

-- Operator-only queue. Human reviewers can act only on the exact revision
-- they inspected. Older reports remain available for account enforcement.
create view wn_private.travel_review_queue as
  select r.revision,r.owner_id,r.country_id,r.tip,r.hidden,r.published_at,t.reason,t.snapshot,t.created_at
  from wn_private.travel_reviews r
  left join wn_private.travel_review_reports t on t.revision=r.revision and t.resolved_at is null
  where r.tip_status='pending' or r.hidden or t.revision is not null
  union all
  select t.revision,t.subject,t.snapshot->>'country_id',null,null,null,t.reason,t.snapshot,t.created_at
  from wn_private.travel_review_reports t where t.resolved_at is null
    and not exists (select 1 from wn_private.travel_reviews r where r.revision=t.revision);
revoke all on wn_private.travel_review_queue from public,anon,authenticated,service_role;

create function wn_private.moderate_travel_review(p_revision uuid,p_action text)
returns void language plpgsql security definer set search_path='' as $$
begin
  if p_action in ('approve_tip','reject_tip') then
    update wn_private.travel_reviews set tip_status=case when p_action='approve_tip' then 'approved' else 'rejected' end
      where revision=p_revision and tip_status='pending';
    if not found then raise exception 'Tip unavailable.'; end if;
  elsif p_action in ('remove','dismiss_reports') then
    perform 1 from wn_private.travel_reviews where revision=p_revision for update;
    update wn_private.travel_review_reports set resolved_at=now() where revision=p_revision and resolved_at is null;
    if p_action='remove' then delete from wn_private.travel_reviews where revision=p_revision;
    else update wn_private.travel_reviews set hidden=false where revision=p_revision; end if;
  else raise exception 'Unknown action.' using errcode='22023'; end if;
end $$;

create function public.country_reviews(p_owner uuid,p_country text) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.country_reviews(p_owner,p_country) $$;
create function public.review_signals(p_owner uuid) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.review_signals(p_owner) $$;
create function public.publish_country_review(
  p_owner uuid,p_country text,p_visit uuid,p_previous uuid,p_rating integer,p_trip text,
  p_highlight text,p_budget integer,p_year integer,p_tip text
) returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.publish_country_review(p_owner,p_country,p_visit,p_previous,p_rating,p_trip,p_highlight,p_budget,p_year,p_tip)
$$;
create function public.review_action(p_owner uuid,p_revision uuid,p_action text,p_reason text) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.review_action(p_owner,p_revision,p_action,p_reason) $$;

alter function wn_private.export_my_data() rename to export_before_reviews;
revoke all on function wn_private.export_before_reviews() from public,anon,authenticated;
create function wn_private.export_my_data() returns jsonb language sql security definer set search_path='' as $$
  select wn_private.export_before_reviews() || jsonb_build_object(
    -- Export the reporter's input and status. Profile snapshots stay with moderators.
    'reports',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'reason',t.reason,'details',t.details,
      'created_at',t.created_at,'status',t.status,'resolved_at',t.resolved_at))
      from wn_private.reports t where reporter_id=wn_private.require_user()),'[]'),
    'travel_review_blocks',coalesce((select jsonb_agg(jsonb_build_object('created_at',b.created_at))
      from wn_private.travel_review_blocks b where blocker=wn_private.require_user()),'[]'),
    'travel_reviews',coalesce((select jsonb_agg(to_jsonb(r)-'owner_id') from wn_private.travel_reviews r
      where owner_id=wn_private.require_user()),'[]'),
    'travel_review_reports',coalesce((select jsonb_agg(to_jsonb(t)-'subject'-'reporter'-'snapshot') from wn_private.travel_review_reports t
      where reporter=wn_private.require_user()),'[]'))
$$;
create or replace function public.export_my_data() returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.export_my_data()
$$;

revoke all on function wn_private.moderate_travel_review(uuid,text),wn_private.unlink_travel_review(),
  wn_private.travel_member(uuid),wn_private.review_json(wn_private.travel_reviews),wn_private.visible_reviews(uuid,text)
  from public,anon,authenticated,service_role;
revoke all on function wn_private.export_my_data(),wn_private.country_reviews(uuid,text),public.country_reviews(uuid,text),
  wn_private.review_signals(uuid),public.review_signals(uuid),
  wn_private.publish_country_review(uuid,text,uuid,uuid,integer,text,text,integer,integer,text),
  public.publish_country_review(uuid,text,uuid,uuid,integer,text,text,integer,integer,text),
  wn_private.review_action(uuid,uuid,text,text),public.review_action(uuid,uuid,text,text)
  from public,anon,authenticated;
grant execute on function wn_private.export_my_data(),wn_private.country_reviews(uuid,text),public.country_reviews(uuid,text),
  wn_private.review_signals(uuid),public.review_signals(uuid),
  wn_private.publish_country_review(uuid,text,uuid,uuid,integer,text,text,integer,integer,text),
  public.publish_country_review(uuid,text,uuid,uuid,integer,text,text,integer,integer,text),
  wn_private.review_action(uuid,uuid,text,text),public.review_action(uuid,uuid,text,text)
  to authenticated;

notify pgrst, 'reload schema';
commit;
