begin;

-- One current version per deliberate trip. A deletion keeps only a marker so a
-- phone returning after months offline cannot re-create the trip by replaying it.
create table public.travel_visits (
  owner_id uuid not null references public.wn_profiles(id) on delete cascade,
  id uuid not null,
  revision bigint not null check (revision > 0),
  operation uuid not null,
  deleted boolean not null,
  country_id text references public.wn_countries(id),
  payload jsonb,
  primary key (owner_id, id),
  unique (owner_id, revision),
  check ((deleted and payload is null and country_id is null)
      or (not deleted and payload is not null and country_id is not null))
);
alter table public.travel_visits enable row level security;
revoke all on public.travel_visits from public, anon, authenticated;
grant select on public.travel_visits to authenticated;
create policy travel_owner_read on public.travel_visits for select to authenticated using (
  owner_id = wn_private.active_user() and exists (
    select from public.wn_profiles p where p.id = owner_id and p.deleting_at is null
  )
);

-- One private country order per traveler, independent of ratings and reviews.
create table wn_private.travel_rankings (
  owner_id uuid primary key references public.wn_profiles(id) on delete cascade,
  revision bigint not null check (revision > 0),
  operation uuid not null,
  ids text[] not null check (cardinality(ids) <= 195)
);
alter table wn_private.travel_rankings enable row level security;
revoke all on wn_private.travel_rankings from public, anon, authenticated;

create function wn_private.validate_visit(v jsonb, visit_id uuid) returns void
language plpgsql set search_path='' as $$
declare k text; y int; m int; d int;
begin
  if jsonb_typeof(v) is distinct from 'object' or octet_length(v::text) > 34000
     or v - array['id','countryId','year','month','day','durationDays','budget','rating','styles','city','memory','createdAt'] <> '{}'
     or lower(v->>'id') is distinct from visit_id::text
     or not exists (select from public.wn_countries where id = v->>'countryId')
     or jsonb_typeof(v->'memory') is distinct from 'string' or length(v->>'memory') > 4000
     or jsonb_typeof(v->'city') is distinct from 'string' or length(v->>'city') > 120
     or jsonb_typeof(v->'createdAt') is distinct from 'number' or length(v->>'createdAt') > 32
     or (v->>'createdAt')::numeric not between 0 and 253402300799
     or jsonb_typeof(v->'styles') is distinct from 'array' or jsonb_array_length(v->'styles') > 20
     or exists (select from jsonb_array_elements(v->'styles') s where jsonb_typeof(s) <> 'string' or length(s #>> '{}') not between 1 and 50)
     or (select count(distinct s) from jsonb_array_elements(v->'styles') s) <> jsonb_array_length(v->'styles') then
    raise exception 'Invalid visit.' using errcode = '22023';
  end if;
  foreach k in array array['year','month','day','durationDays','budget','rating'] loop
    if v ? k and (jsonb_typeof(v->k) <> 'number' or (v->>k) !~ '^[1-9][0-9]{0,4}$') then
      raise exception 'Invalid trip detail.' using errcode = '22023';
    end if;
  end loop;
  y := (v->>'year')::int; m := (v->>'month')::int; d := (v->>'day')::int;
  -- Every reported date must already exist somewhere on Earth.
  if (v->>'rating')::int > 5 or (v->>'budget')::int > 3 or (v->>'durationDays')::int > 36500
     or (y is null and m is not null) or (m is null and d is not null)
     or make_date(y, coalesce(m, 1), coalesce(d, 1)) > ((now() at time zone 'UTC') + interval '14 hours')::date then
    raise exception 'Invalid trip detail.' using errcode = '22023';
  end if;
exception when datetime_field_overflow or invalid_text_representation then
  raise exception 'Invalid visit.' using errcode = '22023';
end $$;
revoke all on function wn_private.validate_visit(jsonb,uuid) from public, anon, authenticated;

create function wn_private.sync_travel_visits(p_owner uuid, p_since bigint, p_changes jsonb, p_ranking jsonb default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  u uuid := wn_private.require_user();
  c jsonb; v jsonb; trip uuid; op uuid; base bigint; removing boolean;
  previous public.travel_visits; latest bigint; touched uuid[] := '{}';
  receipts jsonb; page jsonb; cursor_revision bigint;
  ranking wn_private.travel_rankings; ranking_op uuid; ranking_ids text[]; live_ids text[];
begin
  if p_owner is distinct from u then raise exception 'Account changed.' using errcode = '42501'; end if;
  if p_since is null or p_since < 0 or jsonb_typeof(p_changes) is distinct from 'array'
     or jsonb_array_length(p_changes) > 20 or octet_length(p_changes::text) > 750000 then
    raise exception 'Invalid visit batch.' using errcode = '22023';
  end if;
  -- consume_rate takes the account advisory lock. The row lock also serializes
  -- revisions with deletion and profile changes. No client clock decides a race.
  perform wn_private.consume_rate(u, 'travel_visits', 360, interval '1 hour');
  perform 1 from public.wn_profiles where id = u and deleting_at is null for update;
  if not found then raise exception 'Profile unavailable.' using errcode = '42501'; end if;
  select coalesce(max(revision), 0) into latest from public.travel_visits where owner_id = u;
  if p_since > latest then raise exception 'Invalid visit cursor.' using errcode = '22023'; end if;
  for c in select value from jsonb_array_elements(p_changes) loop
    trip := (c->>'id')::uuid;
    op := (c->>'operation')::uuid;
    base := (c->>'revision')::bigint;
    removing := coalesce((c->>'deleted')::boolean, false);
    v := c->'payload';
    if trip is null or trip = any(touched) or op is null or base is null or base < 0
       or (c ? 'deleted' and jsonb_typeof(c->'deleted') <> 'boolean')
       or (removing and v is not null) then
      raise exception 'Invalid trip operation.' using errcode = '22023';
    end if;
    touched := array_append(touched, trip);
    select * into previous from public.travel_visits where owner_id = u and id = trip;
    -- Return the current version on replay or conflict. Deletion wins even
    -- when a create response was lost or another device has edited the trip.
    if previous.deleted or previous.operation = op then continue; end if;
    if not removing then
      perform wn_private.validate_visit(v, trip);
      if previous.id is null and base <> 0 then raise exception 'Unknown visit.' using errcode = '22023'; end if;
      if previous.revision <> base then continue; end if;
      if previous.country_id <> (v->>'countryId') then raise exception 'Country cannot change.' using errcode = '22023'; end if;
    end if;
    latest := latest + 1;
    insert into public.travel_visits(owner_id, id, revision, operation, deleted, country_id, payload)
    values (u, trip, latest, op, removing, v->>'countryId', v)
    on conflict (owner_id, id) do update set
      revision = excluded.revision, operation = excluded.operation, deleted = excluded.deleted,
      country_id = excluded.country_id, payload = excluded.payload;
  end loop;

  select * into ranking from wn_private.travel_rankings where owner_id = u;
  ranking_ids := coalesce(ranking.ids, '{}');
  if p_ranking is not null then
    base := (p_ranking->>'revision')::bigint;
    op := (p_ranking->>'operation')::uuid;
    if op is null or base is null or base < 0 or (ranking.owner_id is null and base <> 0)
       or jsonb_typeof(p_ranking->'ids') is distinct from 'array'
       or jsonb_array_length(p_ranking->'ids') > 195 or octet_length(p_ranking::text) > 4096 then
      raise exception 'Invalid ranking.' using errcode = '22023';
    end if;
    if base = coalesce(ranking.revision, 0) and op is distinct from ranking.operation then
      ranking_op := op;
      ranking_ids := array(select jsonb_array_elements_text(p_ranking->'ids'));
      if cardinality(ranking_ids) <> (select count(distinct id) from public.wn_countries where id = any(ranking_ids)) then
        raise exception 'Unknown or duplicate ranked country.' using errcode = '22023';
      end if;
    end if;
  end if;
  -- Remove countries whose final visit was deleted, including by another device.
  -- No private country order is projected into explorations or public reviews.
  live_ids := array(select item.c from unnest(ranking_ids) with ordinality as item(c, position)
                    where exists (select from public.travel_visits where owner_id = u and country_id = item.c and not deleted)
                    order by position);
  if ranking_op is not null or live_ids <> ranking_ids then
    insert into wn_private.travel_rankings(owner_id, revision, operation, ids)
    values (u, coalesce(ranking.revision, 0) + 1, coalesce(ranking_op, gen_random_uuid()), live_ids)
    on conflict (owner_id) do update set revision = excluded.revision, operation = excluded.operation, ids = excluded.ids
    returning * into ranking;
  end if;

  select coalesce(jsonb_agg(to_jsonb(t) - 'owner_id' - 'country_id'), '[]') into receipts
    from public.travel_visits t where owner_id = u and id = any(touched);
  select coalesce(jsonb_agg(to_jsonb(t) - 'owner_id' - 'country_id' order by t.revision), '[]'),
         coalesce(max(t.revision), p_since) into page, cursor_revision
    from (select * from public.travel_visits where owner_id = u and revision > p_since order by revision limit 24) t;
  return jsonb_build_object('owner', u, 'rows', page, 'receipts', receipts, 'more', latest > cursor_revision,
                            'ranking', case when ranking.owner_id is not null then to_jsonb(ranking) - 'owner_id' end);
end $$;

create function public.sync_travel_visits(p_owner uuid, p_since bigint, p_changes jsonb, p_ranking jsonb default null) returns jsonb
language sql security invoker set search_path='' as $$
  select wn_private.sync_travel_visits(p_owner, p_since, p_changes, p_ranking)
$$;
revoke all on function public.sync_travel_visits(uuid,bigint,jsonb,jsonb), wn_private.sync_travel_visits(uuid,bigint,jsonb,jsonb) from public, anon;
grant execute on function public.sync_travel_visits(uuid,bigint,jsonb,jsonb), wn_private.sync_travel_visits(uuid,bigint,jsonb,jsonb) to authenticated;

alter function wn_private.export_my_data() rename to export_before_travel;
revoke all on function wn_private.export_before_travel() from public, anon, authenticated;
create function wn_private.export_my_data() returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid := wn_private.require_user();
begin
  if exists (select from public.wn_profiles where id = u and deleting_at is not null) then
    raise exception 'Profile unavailable.' using errcode = '42501';
  end if;
  return wn_private.export_before_travel() || jsonb_build_object('travel_visits', (
    select coalesce(jsonb_agg(payload order by revision), '[]') from public.travel_visits
     where owner_id = u and not deleted
  ), 'travel_ranking', coalesce((
    select to_jsonb(ids) from wn_private.travel_rankings where owner_id = u
  ), '[]'));
end $$;
create or replace function public.export_my_data() returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.export_my_data()
$$;
revoke all on function wn_private.export_my_data() from public, anon, authenticated;
grant execute on function wn_private.export_my_data() to authenticated;
notify pgrst, 'reload schema';
commit;
