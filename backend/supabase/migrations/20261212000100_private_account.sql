begin;

-- Journal, quiz and travel records share this owner key. Create it without
-- submitting a name for moderation or making exploration visible to friends.
-- get_my_profile still returns null until the person sets up a friend profile.
create function wn_private.ensure_private_account() returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := wn_private.require_user();
begin
  insert into public.wn_profiles(id, display_name, avatar, share_exploration)
  values (u, 'Explorer', 'globe', false) on conflict (id) do nothing;
  perform 1 from public.wn_profiles where id = u and deleting_at is null for share;
  if not found then raise exception 'Account unavailable.' using errcode = '42501'; end if;
  return u;
end $$;

create function public.ensure_private_account() returns uuid
language sql security invoker set search_path = '' as $$ select wn_private.ensure_private_account() $$;
revoke all on function public.ensure_private_account(), wn_private.ensure_private_account() from public, anon;
grant execute on function public.ensure_private_account(), wn_private.ensure_private_account() to authenticated;

-- A reviewer can be restricted before choosing a friend profile. Keep just
-- that hold here until restoration, account deletion or explicit profile setup.
create table wn_private.private_account_restrictions (
  user_id uuid primary key references public.wn_profiles(id) on delete cascade,
  restricted_at timestamptz not null
);
alter table wn_private.private_account_restrictions enable row level security;
revoke all on wn_private.private_account_restrictions from public, anon, authenticated, service_role;

-- moderate_user holds the owner row lock through its final audited action.
-- The trigger runs with the moderator function's privileges in that transaction.
create function wn_private.apply_private_account_restriction() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if new.action = 'restore' then
    delete from wn_private.private_account_restrictions where user_id = new.subject_id;
  elsif not exists (select from wn_private.profile_moderation where user_id = new.subject_id) then
    insert into wn_private.private_account_restrictions(user_id, restricted_at)
    values (new.subject_id, new.created_at) on conflict (user_id) do nothing;
  end if;
  return new;
end $$;
revoke all on function wn_private.apply_private_account_restriction() from public, anon, authenticated, service_role;
create trigger apply_private_account_restriction after insert on wn_private.moderation_actions
  for each row when (new.action in ('restrict', 'restore'))
  execute function wn_private.apply_private_account_restriction();

create or replace function wn_private.community_restricted(u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select from wn_private.profile_moderation where user_id = u and restricted_at is not null)
      or exists (select from wn_private.private_account_restrictions where user_id = u)
$$;

-- Invitation RPCs used to treat any owner row as a social profile.
-- Keep the original moderation check and require deliberate profile setup.
create or replace function wn_private.require_sharing_user() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := wn_private.require_user();
begin
  if wn_private.community_restricted(u) or not exists (
    select 1 from wn_private.profile_moderation m join public.wn_profiles p on p.id=m.user_id
    where m.user_id=u and p.deleting_at is null
  ) then raise exception 'Sharing unavailable.' using errcode = '42501'; end if;
  return u;
end $$;

create or replace function wn_private.update_my_profile(p_display_name text,p_avatar text,p_share_exploration boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=wn_private.require_user(); p public.wn_profiles; m wn_private.profile_moderation; candidate text:=btrim(p_display_name); next_status text;
begin
 perform wn_private.consume_rate(u,'profile',30,interval '1 hour');
 if candidate is null or length(candidate) not between 1 and 32 then raise exception 'Choose a name with 1 to 32 characters.' using errcode='22023'; end if;
 insert into public.wn_profiles(id,display_name,avatar,share_exploration) values(u,'Explorer',p_avatar,false) on conflict(id) do nothing;
 select * into p from public.wn_profiles where id=u for update;
 if p.deleting_at is not null then raise exception 'Profile unavailable.' using errcode='22023'; end if;
 -- The same owner lock serializes this transfer with restrict and restore.
 insert into wn_private.profile_moderation(user_id,submitted_name,name_status,photo_status,restricted_at)
 values(u,'Explorer','approved','approved',(select restricted_at from wn_private.private_account_restrictions where user_id=u))
 on conflict(user_id) do nothing;
 if found then delete from wn_private.private_account_restrictions where user_id=u; end if;
 select * into m from wn_private.profile_moderation where user_id=u for update;
 if candidate is distinct from m.submitted_name then
  next_status:=case when candidate=p.display_name or candidate='Explorer' then 'approved' when wn_private.name_prefilter_rejects(candidate) then 'rejected' else 'pending' end;
  update wn_private.profile_moderation set submitted_name=candidate,name_status=next_status,name_revision=gen_random_uuid(),
   name_reason=case when next_status='rejected' then 'invalid_text' end,name_submitted_at=now(),updated_at=now() where user_id=u;
  if next_status='approved' then update public.wn_profiles set display_name=candidate where id=u; end if;
 end if;
 -- A name or photo edit must not replay a stale sharing choice from this device.
 p_share_exploration := coalesce(p_share_exploration, p.share_exploration, false);
 update public.wn_profiles set avatar=p_avatar,share_exploration=p_share_exploration and m.restricted_at is null,updated_at=now() where id=u;
 if not p_share_exploration or m.restricted_at is not null then delete from public.wn_explorations where user_id=u; end if;
 return wn_private.get_my_profile();
end $$;

commit;
