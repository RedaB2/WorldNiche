begin;

-- Private bounded JPEGs, separate from the journal feed. No public object paths
-- or signed links. The owner's auth session is checked on every binary read.
create table wn_private.travel_photos (
  owner_id uuid not null,
  id uuid not null,
  visit_id uuid not null,
  revision bigint not null check (revision > 0),
  created_at double precision not null check (created_at between 0 and 253402300799),
  deleted boolean not null,
  content bytea,
  primary key (owner_id, id),
  unique (owner_id, revision),
  foreign key (owner_id, visit_id) references public.travel_visits(owner_id, id) on delete cascade,
  check ((deleted and content is null and created_at = 0)
    or (not deleted and content is not null and octet_length(content) between 32 and 786432))
);
create index travel_photos_trip on wn_private.travel_photos(owner_id, visit_id) where not deleted;
alter table wn_private.travel_photos enable row level security;
revoke all on wn_private.travel_photos from public, anon, authenticated;

-- sync_travel_visits already holds the profile lock. Keep the revision stream
-- monotonic and erase pixels and dates in the same transaction as the visit.
create function wn_private.erase_visit_photos() returns trigger
language plpgsql security definer set search_path='' as $$
declare latest bigint;
begin
  select coalesce(max(revision),0) into latest from wn_private.travel_photos where owner_id = new.owner_id;
  with marked as (
    select id, row_number() over (order by revision) as n
    from wn_private.travel_photos where owner_id=new.owner_id and visit_id=new.id and not deleted
  )
  update wn_private.travel_photos p set deleted=true, created_at=0, content=null, revision=latest+marked.n
    from marked where p.owner_id=new.owner_id and p.id=marked.id;
  return new;
end $$;
revoke all on function wn_private.erase_visit_photos() from public, anon, authenticated;
create trigger erase_visit_photos after update of deleted on public.travel_visits
  for each row when (new.deleted and not old.deleted) execute function wn_private.erase_visit_photos();

create function wn_private.travel_photos(p_owner uuid, p_action text, p_id uuid default null,
    p_visit uuid default null, p_since bigint default 0, p_created double precision default null,
    p_content text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  u uuid := wn_private.require_user();
  photo wn_private.travel_photos;
  latest bigint;
  entries jsonb;
  image bytea;
  page bigint;
begin
  if p_owner is distinct from u then raise exception 'Account changed.' using errcode='42501'; end if;
  if p_action is null or p_action not in ('list','fetch','upload','remove')
    or (p_action <> 'list' and p_id is null) or p_since is null or p_since < 0 then
    raise exception 'Invalid photo request.' using errcode='22023';
  end if;
  if p_action in ('upload','remove') then
    perform wn_private.consume_rate(u,'travel_photo_changes',360,interval '1 hour');
  else
    perform wn_private.consume_rate(u,'travel_photo_reads',3600,interval '1 hour');
  end if;
  perform 1 from public.wn_profiles where id=u and deleting_at is null for update;
  if not found then raise exception 'Account unavailable.' using errcode='42501'; end if;
  select coalesce(max(revision),0) into latest from wn_private.travel_photos where owner_id=u;
  if p_action='list' then
    if p_since > latest then raise exception 'Invalid photo cursor.' using errcode='22023'; end if;
    select coalesce(jsonb_agg(to_jsonb(r) order by r.revision),'[]'),coalesce(max(r.revision),p_since)
    into entries,page from (
      select id,visit_id,revision,created_at,deleted from wn_private.travel_photos
        where owner_id=u and revision>p_since order by revision limit 64
    ) r;
    return jsonb_build_object('owner',u,'records',entries,'more',page<latest);
  end if;

  select * into photo from wn_private.travel_photos where owner_id=u and id=p_id;
  if p_action='fetch' then
    if photo.id is null then raise exception 'Unavailable photo.' using errcode='42501'; end if;
  else
    if (photo.id is not null and photo.visit_id is distinct from p_visit)
       or not exists(select from public.travel_visits where owner_id=u and id=p_visit and not deleted) then
      raise exception 'Unavailable visit.' using errcode='42501';
    end if;
    if p_action='remove' and photo.deleted is not true then
      insert into wn_private.travel_photos(owner_id,id,visit_id,revision,created_at,deleted)
      values(u,p_id,p_visit,latest+1,0,true)
      on conflict(owner_id,id) do update set deleted=true, created_at=0, content=null, revision=excluded.revision
      returning * into photo;
    elsif p_action='upload' and photo.id is null then
      if p_content is null or length(p_content)>1048576 or p_created is null
        or p_created not between 0 and 253402300799 then
        raise exception 'Invalid photo size or date.' using errcode='22023';
      end if;
      image := decode(p_content,'base64');
      if octet_length(image) not between 32 and 786432 or substring(image from 1 for 3)<>decode('ffd8ff','hex')
        or substring(image from octet_length(image)-1)<>decode('ffd9','hex')
        or position(decode('ffe1','hex') in image)>0 or position(decode('ffed','hex') in image)>0 then
        raise exception 'Expected a stripped JPEG.' using errcode='22023';
      end if;
      if (select count(*) from wn_private.travel_photos where owner_id=u and visit_id=p_visit and not deleted)>=8 then
        raise exception 'Up to eight photos per trip.' using errcode='22023';
      end if;
      insert into wn_private.travel_photos(owner_id,id,visit_id,revision,created_at,deleted,content)
      values(u,p_id,p_visit,latest+1,p_created,false,image) returning * into photo;
    end if;
  end if;
  -- Replaying an upload never replaces a remote photo or revives a deletion.
  entries := jsonb_build_array(jsonb_build_object('id',photo.id,'visit_id',photo.visit_id,
    'revision',photo.revision,'created_at',photo.created_at,'deleted',photo.deleted));
  return jsonb_build_object('owner',u,'records',entries,'more',false,'content',
    case when p_action='fetch' and not photo.deleted then replace(encode(photo.content,'base64'),E'\n','') end);
end $$;

create function public.travel_photos(p_owner uuid, p_action text, p_id uuid default null,
    p_visit uuid default null, p_since bigint default 0, p_created double precision default null,
    p_content text default null) returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.travel_photos(p_owner,p_action,p_id,p_visit,p_since,p_created,p_content)
$$;
revoke all on function public.travel_photos(uuid,text,uuid,uuid,bigint,double precision,text),
  wn_private.travel_photos(uuid,text,uuid,uuid,bigint,double precision,text) from public, anon;
grant execute on function public.travel_photos(uuid,text,uuid,uuid,bigint,double precision,text),
  wn_private.travel_photos(uuid,text,uuid,uuid,bigint,double precision,text) to authenticated;
notify pgrst,'reload schema';
commit;
