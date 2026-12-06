-- Premium extras (P20 for 30 days, bought on the Subscribe page; included with men's messaging
-- subscription). Payments and who has Premium are in supabase/member_subscriptions.sql.
--
--   1. Shown first in Discover: Premium members come first in browse_member_profiles.
--   2. See who liked you: from the Premium start date, members in the payment countries
--      (Botswana for now) without Premium see HOW MANY people liked them, but not who.
--      Matches (mutual likes) stay free for everyone. Members elsewhere keep it free.
--   3. A crown badge: premium_badges() tells the pages which members to show with a crown.
--
-- Apply AFTER member_subscriptions.sql, likes_and_matches.sql and smart_discovery.sql.
-- Safe to rerun. If you rerun likes_and_matches.sql or smart_discovery.sql later, rerun this
-- file afterwards. No member, like or message is changed.
begin;

do $preflight$
begin
  if to_regprocedure('public.pk_premium_locked(uuid)') is null
     or to_regprocedure('public.browse_member_profiles(text,integer,integer,text,text,integer,integer)') is null
     or (to_regprocedure('public.list_likes(text)') is null and to_regprocedure('public.pk_list_likes_base(text)') is null) then
    raise exception 'Apply member_subscriptions.sql, likes_and_matches.sql and smart_discovery.sql first; no changes applied';
  end if;
end;
$preflight$;

-- Keep the original like functions under new names (first run only); the versions below
-- call them and hide who liked you when that is locked.
do $rename$
begin
  if to_regprocedure('public.pk_list_likes_base(text)') is null then
    alter function public.list_likes(text) rename to pk_list_likes_base;
  end if;
  if to_regprocedure('public.pk_like_status_base(uuid[])') is null then
    alter function public.like_status(uuid[]) rename to pk_like_status_base;
  end if;
  if to_regprocedure('public.pk_daily_matches_base(integer)') is null and to_regprocedure('public.daily_matches(integer)') is not null then
    alter function public.daily_matches(integer) rename to pk_daily_matches_base;
  end if;
end;
$rename$;
revoke all on function public.pk_list_likes_base(text) from public, anon, authenticated;
revoke all on function public.pk_like_status_base(uuid[]) from public, anon, authenticated;
do $revoke$ begin
  if to_regprocedure('public.pk_daily_matches_base(integer)') is not null then
    revoke all on function public.pk_daily_matches_base(integer) from public, anon, authenticated;
  end if;
end; $revoke$;

-- 'liked_me' without Premium (where it is locked): one row per like with only the time;
-- the page shows the count with blurred cards. 'matches' is always shown in full.
drop function if exists public.list_likes(text);
create function public.list_likes(p_kind text)
returns table (id uuid, first_name text, age integer, gender text, location text, city text,
               relationship_goal text, profile_photo_path text, liked_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_kind = 'liked_me' and public.pk_premium_locked(public.current_member_id()) then
    return query select null::uuid, null::text, null::integer, null::text, null::text, null::text,
                        null::text, null::text, b.liked_at
                 from public.pk_list_likes_base(p_kind) b;
    return;
  end if;
  return query select * from public.pk_list_likes_base(p_kind);
end;
$$;
revoke all on function public.list_likes(text) from public, anon;
grant execute on function public.list_likes(text) to authenticated;

-- "Did they like me" is only shown for a match when who liked you is locked.
drop function if exists public.like_status(uuid[]);
create function public.like_status(p_member_ids uuid[])
returns table (id uuid, i_liked boolean, liked_me boolean)
language plpgsql stable security definer set search_path = ''
as $$
declare
  locked boolean := public.pk_premium_locked(public.current_member_id());
begin
  return query select b.id, b.i_liked, case when locked then b.liked_me and b.i_liked else b.liked_me end
               from public.pk_like_status_base(p_member_ids) b;
end;
$$;
revoke all on function public.like_status(uuid[]) from public, anon;
grant execute on function public.like_status(uuid[]) to authenticated;

do $daily$
begin
  if to_regprocedure('public.pk_daily_matches_base(integer)') is not null then
    execute 'drop function if exists public.daily_matches(integer)';
    execute $f$
      create function public.daily_matches(p_limit integer default 5)
      returns table (id uuid, first_name text, age integer, gender text, location text, city text,
                     relationship_goal text, bio text, profile_photo_path text, likes_me boolean,
                     reasons text[])
      language plpgsql stable security definer set search_path = ''
      as $body$
      declare
        locked boolean := public.pk_premium_locked(public.current_member_id());
      begin
        return query
        select b.id, b.first_name, b.age, b.gender, b.location, b.city, b.relationship_goal, b.bio,
               b.profile_photo_path,
               case when locked then false else b.likes_me end,
               case when locked then array(select r from unnest(b.reasons) r where r not like 'Already likes you%') else b.reasons end
        from public.pk_daily_matches_base(p_limit) b;
      end;
      $body$
    $f$;
    execute 'revoke all on function public.daily_matches(integer) from public, anon';
    execute 'grant execute on function public.daily_matches(integer) to authenticated';
  end if;
end;
$daily$;

-- Discover: the same order as before, with Premium members first.
create or replace function public.browse_member_profiles(
  p_country text default null,
  p_min_age integer default 18,
  p_max_age integer default 120,
  p_relationship_goal text default null,
  p_gender text default null,
  p_limit integer default 24,
  p_offset integer default 0
)
returns table (
  id uuid, first_name text, age integer, gender text, location text, city text,
  relationship_goal text, bio text, interests text, profile_photo_path text,
  created_at timestamptz, total_count bigint
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  me uuid := public.require_approved_member();
  min_age integer := greatest(18, coalesce(p_min_age, 18));
  max_age integer := least(120, coalesce(p_max_age, 120));
  page_size integer := least(50, greatest(1, coalesce(p_limit, 24)));
  page_offset integer := greatest(0, coalesce(p_offset, 0));
  my_city text;
  my_country text;
  photo_missing boolean := false;
begin
  -- New members add a photo before browsing (supabase/photo_required.sql, when applied).
  if to_regprocedure('public.pk_photo_required(uuid)') is not null then
    execute 'select public.pk_photo_required($1)' into photo_missing using me;
    if photo_missing then
      raise exception 'Add your profile photo to start meeting people.' using errcode = 'PKPHT';
    end if;
  end if;
  select public.normalized_city(own.city), own.location into my_city, my_country
  from public.members own where own.id = me;

  return query
  with visible as (
    select m.id, m.first_name, m.age, m.gender, m.location, m.city,
           m.relationship_goal, m.bio, m.interests,
           case
             when m.profile_photo_url is not null
              and (storage.foldername(m.profile_photo_url))[1] = m.user_id::text
             then m.profile_photo_url
           end as photo_path,
           m.created_at,
           public.member_last_active(m.id) as last_active,
           public.pk_is_premium(m.id) as premium
    from public.members m
    where m.approved = true and m.age >= 18 and m.user_id is not null
      and m.id <> me
      and m.is_official = false
      and public.members_share_audience(me, m.id)
      and m.age between min_age and max_age
      and (nullif(p_country, '') is null or m.location = p_country)
      and (nullif(p_relationship_goal, '') is null or m.relationship_goal = p_relationship_goal)
      and (nullif(p_gender, '') is null or m.gender = p_gender)
      and not public.members_are_blocked(me, m.id)
  )
  select v.id, v.first_name, v.age, v.gender, v.location, v.city,
         v.relationship_goal, v.bio, v.interests, v.photo_path,
         v.created_at,
         count(*) over ()
  from visible v
  order by
    v.premium desc,
    (v.photo_path is not null) desc,
    (v.last_active > now() - interval '3 days') desc nulls last,
    (my_city is not null and v.location = my_country
      and public.normalized_city(v.city) = my_city) desc,
    (v.location = my_country) desc,
    v.last_active desc nulls last,
    v.created_at desc,
    v.id
  limit page_size offset page_offset;
end;
$$;

-- Which of these members have Premium (for the crown badge). Only for signed-in members.
create or replace function public.premium_badges(p_member_ids uuid[])
returns table (id uuid)
language sql stable security definer set search_path = ''
as $$
  select x.mid from unnest(coalesce(p_member_ids[1:100], array[]::uuid[])) as x(mid)
  where public.current_member_id() is not null and public.pk_is_premium(x.mid)
$$;
revoke all on function public.premium_badges(uuid[]) from public, anon;
grant execute on function public.premium_badges(uuid[]) to authenticated;

commit;
