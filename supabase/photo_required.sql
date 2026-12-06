-- New members need a profile photo before they can browse Discover or send messages
-- (December 2026). The owner can also check new photos and remove ones that are not genuine;
-- that member is then asked for a new photo too. Joining stays quick: the photo is asked for straight after joining.
-- Members who joined BEFORE this file was first applied are not affected, with or without a
-- photo. The official founder account and the owner's test accounts are never asked.
-- Writing to the official founder account (for help) stays possible without a photo.
--
-- Apply after member_subscriptions.sql. Safe to rerun (the start time is kept). Discover is
-- checked by browse_member_profiles in premium.sql, which uses this file when it is present.
-- To switch it off:
--   drop trigger if exists photo_required_before_messages on public.member_messages;
--   update public.pk_settings set value = to_jsonb('infinity'::timestamptz) where key = 'photo_required_from';
begin;

do $preflight$
begin
  if to_regclass('public.pk_settings') is null or to_regclass('public.member_messages') is null
     or to_regprocedure('public.current_member_id()') is null then
    raise exception 'Apply supabase/member_subscriptions.sql first; no changes applied';
  end if;
end;
$preflight$;

-- Photo checks by the owner (owner console "New photos to check"): the photo the owner last
-- accepted, and when the owner last removed a photo that was not genuine. A member whose photo
-- was removed must add a new one before meeting people, whenever they joined.
alter table public.members add column if not exists photo_reviewed_path text;
alter table public.members add column if not exists photo_removed_at timestamptz;
revoke update (photo_reviewed_path, photo_removed_at) on public.members from public, anon, authenticated;

-- Members who join from this moment on need a photo.
insert into public.pk_settings (key, value) values ('photo_required_from', to_jsonb(now()))
  on conflict (key) do nothing;

create or replace function public.pk_photo_required(p_member_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select (m.created_at >= coalesce((select (s.value #>> '{}')::timestamptz from public.pk_settings s
                                      where s.key = 'photo_required_from'), 'infinity')
            or m.photo_removed_at is not null)
       and nullif(trim(coalesce(m.profile_photo_url, '')), '') is null
       and not coalesce(m.is_official, false) and not coalesce(m.is_test_account, false)
    from public.members m where m.id = p_member_id), false)
$$;
revoke all on function public.pk_photo_required(uuid) from public, anon, authenticated;

-- For the pages: does the signed-in member still need to add a photo?
create or replace function public.my_photo_required()
returns boolean language sql stable security definer set search_path = ''
as $$ select public.pk_photo_required(public.current_member_id()) $$;
revoke all on function public.my_photo_required() from public, anon;
grant execute on function public.my_photo_required() to authenticated;

create or replace function public.pk_require_profile_photo()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.members o where o.id = new.recipient_member_id and coalesce(o.is_official, false)) then
    return new;
  end if;
  if public.pk_photo_required(new.sender_member_id) then
    raise exception 'Add your profile photo to start chatting. It takes less than a minute.' using errcode = 'PKPHT';
  end if;
  return new;
end;
$$;
revoke all on function public.pk_require_profile_photo() from public, anon, authenticated;
-- Named to run before the subscription check, so a new member is asked for the photo first.
drop trigger if exists photo_required_before_messages on public.member_messages;
create trigger photo_required_before_messages before insert on public.member_messages
  for each row execute function public.pk_require_profile_photo();

commit;
