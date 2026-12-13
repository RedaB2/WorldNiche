begin;

-- A public link is independent of friendships, invitations and reading settings.
-- Store the exact selection, never a reference that expands with future trips.
create table wn_private.passport_links (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.wn_profiles(id) on delete cascade,
  token_hash bytea unique not null check (octet_length(token_hash) = 32),
  expires_at timestamptz not null default (statement_timestamp() + interval '168 hours'),
  countries text[] not null check (array_ndims(countries) = 1 and cardinality(countries) between 1 and 12),
  design text not null check (design in ('atlas','stamps','poster')),
  palette text not null check (palette in ('pine','paper','clay','dusk')),
  format text not null check (format in ('portrait','square','story'))
);
create index passport_links_owner on wn_private.passport_links(owner_id, expires_at);
create index passport_links_expiry on wn_private.passport_links(expires_at);
alter table wn_private.passport_links enable row level security;
revoke all on wn_private.passport_links from public, anon, authenticated, service_role;

-- Use a positive allowlist for both audiences. Only creation returns a token.
create function wn_private.passport_card(l wn_private.passport_links) returns jsonb
language sql immutable set search_path='' as $$
  select jsonb_build_object('countries', l.countries, 'design', l.design, 'palette', l.palette, 'format', l.format)
$$;

-- Volatile keeps PostgREST from accepting bearer tokens in GET query strings.
-- Preview requests are read-only and never debit the sender's quota.
create function public.passport_link_preview(p_token text) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
begin
  if p_token is null or octet_length(p_token) <> 64 or p_token collate "C" !~ '^[0-9a-f]{64}$' then
    return null;
  end if;
  return (
    select wn_private.passport_card(l) from wn_private.passport_links l
      join public.wn_profiles p on p.id = l.owner_id
    where l.token_hash = extensions.digest(p_token, 'sha256') and l.expires_at > statement_timestamp()
      and p.deleting_at is null and not wn_private.community_restricted(l.owner_id)
  );
end $$;

create function wn_private.create_passport_link(
  p_owner uuid, p_countries text[], p_design text, p_palette text, p_format text
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  u uuid := wn_private.travel_member(p_owner);
  selected text[]; token text; created wn_private.passport_links;
begin
  if p_countries is null or cardinality(p_countries) not between 1 and 12 or array_ndims(p_countries) <> 1
     or p_design is null or p_design not in ('atlas','stamps','poster')
     or p_palette is null or p_palette not in ('pine','paper','clay','dusk')
     or p_format is null or p_format not in ('portrait','square','story') then
    raise exception 'Invalid Passport selection.' using errcode='22023';
  end if;

  -- Use the same account and profile lock order as visit sync. Both the
  -- remaining quota and the selection are checked after any earlier writer.
  begin
    perform wn_private.consume_rate(u,'create_passport_link',20,interval '24 hours');
  exception when raise_exception then
    raise exception 'Daily Passport link limit reached.' using errcode='PT429';
  end;
  perform 1 from public.wn_profiles where id=u and deleting_at is null for update;
  if not found or wn_private.active_user() is distinct from u or wn_private.community_restricted(u) or exists (
    -- Older schemas could record a restriction before friend profile setup.
    select from wn_private.moderation_actions a where a.subject_id=u and a.action='restrict'
      and not exists (select from wn_private.moderation_actions r
        where r.subject_id=u and r.action='restore' and r.created_at > a.created_at)
  ) then raise exception 'Sharing unavailable.' using errcode='42501'; end if;

  -- Project from the catalog, never copy arbitrary strings or visit payloads.
  selected := array(
    select c.id from public.wn_countries c where c.id = any(p_countries)
      and exists (select from public.travel_visits v where v.owner_id=u and v.country_id=c.id and not v.deleted)
    order by c.id collate "C"
  );
  if cardinality(selected) <> cardinality(p_countries) then
    raise exception 'Check the selected countries.' using errcode='22023';
  end if;
  delete from wn_private.passport_links where owner_id=u and expires_at <= statement_timestamp();
  if (select count(*) from wn_private.passport_links where owner_id=u) >= 10 then
    raise exception 'Revoke an older Passport link first.' using errcode='PT429';
  end if;

  token := encode(extensions.gen_random_bytes(32),'hex');
  insert into wn_private.passport_links(owner_id,token_hash,countries,design,palette,format)
    values (u,extensions.digest(token,'sha256'),selected,p_design,p_palette,p_format) returning * into created;
  return wn_private.passport_card(created) ||
    jsonb_build_object('id',created.id,'expires_at',created.expires_at,'token',token);
end $$;

create function wn_private.my_passport_links(p_owner uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare u uuid := wn_private.require_user();
begin
  -- Account export also works before the first private profile row exists.
  if p_owner is distinct from u or exists (select from public.wn_profiles where id=u and deleting_at is not null)
    then raise exception 'Account unavailable.' using errcode='42501'; end if;
  return (select coalesce(jsonb_agg(
    wn_private.passport_card(l) || jsonb_build_object('id',l.id,'expires_at',l.expires_at)
    order by l.expires_at desc,l.id), '[]')
    from wn_private.passport_links l where l.owner_id=u and l.expires_at > statement_timestamp());
end $$;

create function wn_private.revoke_passport_link(p_owner uuid, p_id uuid) returns boolean
language plpgsql security definer set search_path='' as $$
declare u uuid := wn_private.travel_member(p_owner);
begin
  delete from wn_private.passport_links where owner_id=u and id=p_id;
  return found;
end $$;

-- Never restore a snapshot after deletion, restriction, or a later return trip.
create function wn_private.remove_passport_links() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='travel_visits' then
    if tg_op='UPDATE' and new.country_id=old.country_id then return null; end if;
    if not exists (select from public.travel_visits
      where owner_id=old.owner_id and country_id=old.country_id and not deleted) then
      delete from wn_private.passport_links where owner_id=old.owner_id and old.country_id=any(countries);
    end if;
  elsif tg_table_name='wn_profiles' then
    delete from wn_private.passport_links where owner_id=new.id;
  elsif tg_table_name='profile_moderation' then
    delete from wn_private.passport_links where owner_id=new.user_id;
  else
    delete from wn_private.passport_links where owner_id=new.subject_id;
  end if;
  return null;
end $$;
create trigger close_passport_links_on_last_visit after update of country_id, deleted or delete on public.travel_visits
  for each row when (old.country_id is not null) execute function wn_private.remove_passport_links();
create trigger close_passport_links_on_deletion after update of deleting_at on public.wn_profiles
  for each row when (new.deleting_at is not null) execute function wn_private.remove_passport_links();
create trigger close_passport_links_on_restriction after insert or update of restricted_at on wn_private.profile_moderation
  for each row when (new.restricted_at is not null) execute function wn_private.remove_passport_links();
create trigger close_passport_links_on_private_restriction after insert on wn_private.moderation_actions
  for each row when (new.action='restrict') execute function wn_private.remove_passport_links();

create function public.create_passport_link(
  p_owner uuid, p_countries text[], p_design text, p_palette text, p_format text
) returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.create_passport_link(p_owner,p_countries,p_design,p_palette,p_format)
$$;
create function public.my_passport_links(p_owner uuid) returns jsonb
language sql security invoker set search_path='' as $$ select wn_private.my_passport_links(p_owner) $$;
create function public.revoke_passport_link(p_owner uuid, p_id uuid) returns boolean
language sql security invoker set search_path='' as $$ select wn_private.revoke_passport_link(p_owner,p_id) $$;

-- Preserve all prior export keys. A data export must not reopen a shared link.
alter function wn_private.export_my_data() rename to export_before_passport_links;
revoke all on function wn_private.export_before_passport_links() from public, anon, authenticated, service_role;
create function wn_private.export_my_data() returns jsonb language sql security definer set search_path='' as $$
  select wn_private.export_before_passport_links() ||
    jsonb_build_object('passport_links',wn_private.my_passport_links(wn_private.require_user()))
$$;
create or replace function public.export_my_data() returns jsonb language sql security invoker set search_path='' as $$
  select wn_private.export_my_data()
$$;

revoke all on function wn_private.passport_card(wn_private.passport_links),wn_private.remove_passport_links(),
  public.passport_link_preview(text) from public, anon, authenticated, service_role;
grant execute on function public.passport_link_preview(text) to anon,authenticated;
revoke all on function wn_private.export_my_data(),wn_private.create_passport_link(uuid,text[],text,text,text),
  public.create_passport_link(uuid,text[],text,text,text),wn_private.my_passport_links(uuid),public.my_passport_links(uuid),
  wn_private.revoke_passport_link(uuid,uuid),public.revoke_passport_link(uuid,uuid)
  from public, anon, authenticated, service_role;
grant execute on function wn_private.export_my_data(),wn_private.create_passport_link(uuid,text[],text,text,text),
  public.create_passport_link(uuid,text[],text,text,text),wn_private.my_passport_links(uuid),public.my_passport_links(uuid),
  wn_private.revoke_passport_link(uuid,uuid),public.revoke_passport_link(uuid,uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
