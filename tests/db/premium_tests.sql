-- Behavioural tests for supabase/premium.sql (synthetic data; runs after subscription_tests.sql).
\set ON_ERROR_STOP 1
\set QUIET 1
select set_config('t.' || n, (select id::text from members where user_id = ('5b5b5b5b-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid), false)
from (values (1, 'kgosi'), (2, 'naledi'), (3, 'chanda')) v(i, n);
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('6c6c6c6c-0000-4000-8000-000000000001', 'pr-mwila@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Mwila","age":27,"gender":"Woman","location":"Zambia","city":"Lusaka","relationship_goal":"Marriage","bio":"x"}'),
 ('6c6c6c6c-0000-4000-8000-000000000002', 'pr-boitumelo@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Boitumelo","age":29,"gender":"Woman","location":"Botswana","city":"Gaborone","relationship_goal":"Marriage","bio":"x"}');
update members set approved = true, created_at = now() - interval '10 days' where user_id::text like '6c6c6c6c-%';
select set_config('t.mwila', (select id::text from members where user_id = '6c6c6c6c-0000-4000-8000-000000000001'), false);
select set_config('t.boitumelo', (select id::text from members where user_id = '6c6c6c6c-0000-4000-8000-000000000002'), false);
update members set paid_until = null, premium_until = null where id = current_setting('t.kgosi')::uuid;
insert into member_likes (liker_id, liked_id) values
  (current_setting('t.kgosi')::uuid, current_setting('t.boitumelo')::uuid),
  (current_setting('t.kgosi')::uuid, current_setting('t.mwila')::uuid);

select t_assert((select (value #>> '{}')::timestamptz between now() + interval '6 days' and now() + interval '7 days 1 minute' from pk_settings where key = 'premium_from'), 'PREMIUM: starts when men start paying (7 days after payments started)');

-- Before the start date nobody loses anything.
begin; select set_config('request.jwt.claim.sub', '6c6c6c6c-0000-4000-8000-000000000002', true); set local role authenticated;
select t_assert((select first_name = 'Kgosi' from list_likes('liked_me')), 'PREMIUM: before the start date, who liked you stays free');
commit;

update pk_settings set value = to_jsonb(now() - interval '1 minute') where key = 'premium_from';

begin; select set_config('request.jwt.claim.sub', '6c6c6c6c-0000-4000-8000-000000000002', true); set local role authenticated;
select t_assert((select count(*) = 1 and bool_and(id is null and first_name is null and profile_photo_path is null and liked_at is not null) from list_likes('liked_me')), 'PREMIUM: without Premium in Botswana she sees that 1 person liked her, but not who');
select t_assert((select not liked_me from like_status(array[current_setting('t.kgosi')::uuid])), 'PREMIUM: profile cards do not reveal who liked her either');
select t_assert((select count(*) >= 0 from daily_matches(5)), 'PREMIUM: daily matches still work while locked');
select t_assert((select not bool_or(likes_me) and not bool_or(exists (select 1 from unnest(reasons) r where r like 'Already likes you%')) from daily_matches(5)) is not false, 'PREMIUM: daily matches do not reveal likes while locked');
select t_assert((select premium_available and not is_premium from my_subscription()), 'PREMIUM: she can see Premium is available to her');
select t_denied('update members set premium_until = now() + interval ''1 year'' where user_id = auth.uid()', 'PREMIUM: a member cannot give herself Premium');
-- Liking him back makes a match, and matches are always shown in full.
select like_member(current_setting('t.kgosi')::uuid);
select t_assert((select first_name = 'Kgosi' from list_likes('matches')), 'PREMIUM: matches stay free for everyone');
select t_assert((select liked_me from like_status(array[current_setting('t.kgosi')::uuid])), 'PREMIUM: a match is shown on the card');
select set_config('t.prem', submit_member_payment('premium', 'PP241201.1200.P20001', '72333444')::text, false);
commit;
select t_assert((select amount_pula = 20 from member_payments where reference = 'PP241201.1200.P20001'), 'PREMIUM: Premium costs P20');

begin; set local role service_role;
select t_assert((select paid_until between now() + interval '29 days 23 hours' and now() + interval '30 days 1 minute' from pk_confirm_member_payment(current_setting('t.prem')::uuid)), 'PREMIUM: confirming Premium gives 30 days');
commit;
select t_assert((select premium_until > now() + interval '29 days' and paid_until is null from members where id = current_setting('t.boitumelo')::uuid), 'PREMIUM: Premium does not count as a messaging subscription');
insert into member_likes (liker_id, liked_id) values (current_setting('t.chanda')::uuid, current_setting('t.boitumelo')::uuid) on conflict do nothing;
begin; select set_config('request.jwt.claim.sub', '6c6c6c6c-0000-4000-8000-000000000002', true); set local role authenticated;
select t_assert((select bool_and(first_name is not null) and count(*) >= 1 from list_likes('liked_me')), 'PREMIUM: with Premium she sees who liked her');
select t_assert((select is_premium from my_subscription()), 'PREMIUM: she is told she has Premium');
commit;

begin; select set_config('request.jwt.claim.sub', '6c6c6c6c-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert((select first_name = 'Kgosi' from list_likes('liked_me')), 'PREMIUM: members outside Botswana keep who liked you free');
select t_assert((select not premium_available from my_subscription()), 'PREMIUM: and are not offered Premium yet');
select t_assert((select count(*) = 1 from premium_badges(array[current_setting('t.boitumelo')::uuid, current_setting('t.kgosi')::uuid])), 'PREMIUM: only Premium members get the crown');
select t_assert((with o as (select id, row_number() over () n from browse_member_profiles(p_limit => 50)),
                       p as (select id from premium_badges((select array_agg(id) from o)))
                  select exists (select 1 from o where o.id = current_setting('t.boitumelo')::uuid)
                     and not exists (select 1 from o where o.id not in (select id from p)
                                     and o.n < (select n from o where o.id = current_setting('t.boitumelo')::uuid))),
  'PREMIUM: Premium members are shown first in Discover');
commit;

-- Men with an active messaging subscription have Premium included.
update members set paid_until = now() + interval '7 days' where id = current_setting('t.kgosi')::uuid;
select t_assert(pk_is_premium(current_setting('t.kgosi')::uuid), 'PREMIUM: included with a messaging subscription');
begin; set local role anon;
select t_denied('select premium_badges(array[''' || current_setting('t.kgosi') || '''::uuid])', 'PREMIUM: visitors cannot ask who has Premium');
commit;
