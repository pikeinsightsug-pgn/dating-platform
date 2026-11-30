-- Behavioural tests for supabase/referral_rewards.sql (synthetic data only).
-- Runs after subscription_tests.sql, invites.sql and referral_rewards.sql in run-db-tests.sh.
\set ON_ERROR_STOP 1
\set QUIET 1

insert into members (first_name, age, gender, location, city, relationship_goal, bio, approved) values
 ('RefOne', 30, 'Man', 'Botswana', 'Gaborone', 'Marriage', 'x', true),
 ('RefTwo', 29, 'Woman', 'Botswana', 'Gaborone', 'Marriage', 'x', true),
 ('FriendA', 31, 'Man', 'Botswana', 'Gaborone', 'Marriage', 'x', true),
 ('FriendB', 32, 'Man', 'Botswana', 'Francistown', 'Marriage', 'x', true),
 ('FriendC', 33, 'Man', 'Botswana', 'Maun', 'Marriage', 'x', true),
 ('FriendD', 34, 'Man', 'Botswana', 'Kasane', 'Marriage', 'x', true),
 ('FriendE', 35, 'Man', 'Botswana', 'Serowe', 'Marriage', 'x', true),
 ('Loner', 36, 'Man', 'Botswana', 'Palapye', 'Marriage', 'x', true);
create function pg_temp.m(name text) returns uuid language sql as $$
  select id from public.members where first_name = name
$$;
insert into auth.users (id, email, email_confirmed_at) values
 ('7c7c7c7c-0000-4000-8000-000000000001', 'ref-one@test.invalid', now()),
 ('7c7c7c7c-0000-4000-8000-000000000002', 'ref-two@test.invalid', now());
update members set user_id = '7c7c7c7c-0000-4000-8000-000000000001' where first_name = 'RefOne';
update members set user_id = '7c7c7c7c-0000-4000-8000-000000000002' where first_name = 'RefTwo';
update members set invited_by = pg_temp.m('RefOne') where first_name in ('FriendA', 'FriendB', 'FriendC');
update members set invited_by = pg_temp.m('RefTwo') where first_name in ('FriendD', 'FriendE');

create function pg_temp.pay(who text, plan text, phone text) returns uuid language sql as $$
  insert into public.member_payments (member_id, plan, amount_pula, reference, payer_phone)
  values (pg_temp.m(who), plan, case plan when 'weekly' then 10 else 30 end,
          'REF' || substr(md5(random()::text), 1, 10), phone)
  returning id
$$;
create function pg_temp.confirm(payment uuid) returns void language plpgsql as $$
begin
  set local role service_role;
  perform public.pk_confirm_member_payment(payment);
  reset role;
end;
$$;
create function pg_temp.days_left(ts timestamptz) returns numeric language sql as $$
  select round(extract(epoch from (ts - now())) / 86400.0, 1)
$$;

-- The inviter's own payment (used for the same-phone check later).
select pg_temp.confirm(pg_temp.pay('RefOne', 'weekly', '72111111'));
select t_assert((select free_until is null and pg_temp.days_left(paid_until) = 7 from members where id = pg_temp.m('RefOne')), 'REFERRALS: the inviter starts with no free days');

-- A friend's first confirmed payment rewards both people.
select pg_temp.confirm(pg_temp.pay('FriendA', 'weekly', '72222222'));
select t_assert((select pg_temp.days_left(free_until) = 7 from members where id = pg_temp.m('RefOne')), 'REFERRALS: the inviter gets 7 free days when an invited friend''s first payment is confirmed');
select t_assert((select pg_temp.days_left(paid_until) = 10 from members where id = pg_temp.m('FriendA')), 'REFERRALS: the invited friend gets 3 extra days on top of the weekly plan (10 days)');
select t_assert((select status = 'rewarded' and inviter_days = 7 and welcome_days = 3 from referral_rewards where invited_id = pg_temp.m('FriendA')), 'REFERRALS: the reward is recorded');

-- Paying again does not reward again.
select pg_temp.confirm(pg_temp.pay('FriendA', 'monthly', '72222222'));
select t_assert((select count(*) = 1 from referral_rewards where invited_id = pg_temp.m('FriendA')), 'REFERRALS: each friend rewards the inviter only once');
select t_assert((select pg_temp.days_left(free_until) = 7 from members where id = pg_temp.m('RefOne')), 'REFERRALS: a friend''s renewal does not add more free days');
select t_assert((select pg_temp.days_left(paid_until) = 40 from members where id = pg_temp.m('FriendA')), 'REFERRALS: the friend''s renewal adds only the plan');

-- Pending or rejected payments give nothing; members who were not invited give nothing.
select set_config('t.payb', pg_temp.pay('FriendB', 'weekly', '72333333')::text, false);
select t_assert(not exists (select 1 from referral_rewards where invited_id = pg_temp.m('FriendB')), 'REFERRALS: a payment waiting for confirmation gives no reward');
select pk_reject_member_payment(current_setting('t.payb')::uuid, 'not found');
select t_assert(not exists (select 1 from referral_rewards where invited_id = pg_temp.m('FriendB')), 'REFERRALS: a rejected payment gives no reward');
select pg_temp.confirm(pg_temp.pay('Loner', 'weekly', '72444444'));
select t_assert(not exists (select 1 from referral_rewards where invited_id = pg_temp.m('Loner')), 'REFERRALS: a member who was not invited creates no reward');

-- Same person with a second account: paid from the inviter's own phone.
select pg_temp.confirm(pg_temp.pay('FriendB', 'weekly', '+26772111111'));
select t_assert((select status = 'same_phone' and inviter_days = 0 and welcome_days = 0 from referral_rewards where invited_id = pg_temp.m('FriendB')), 'REFERRALS: no reward when the friend paid from the inviter''s own phone number');
select t_assert((select pg_temp.days_left(free_until) = 7 from members where id = pg_temp.m('RefOne')), 'REFERRALS: ... and the inviter''s free days do not change');
select t_assert((select pg_temp.days_left(paid_until) = 7 from members where id = pg_temp.m('FriendB')), 'REFERRALS: ... and the friend gets only the plan');

-- Monthly cap: the inviter stops earning, the friend still gets the welcome days.
update pk_settings set value = '1' where key = 'referral_monthly_cap';
select pg_temp.confirm(pg_temp.pay('FriendC', 'monthly', '72555555'));
select t_assert((select status = 'over_cap' and inviter_days = 0 and welcome_days = 3 from referral_rewards where invited_id = pg_temp.m('FriendC')), 'REFERRALS: over the monthly cap the inviter earns nothing more');
select t_assert((select pg_temp.days_left(paid_until) = 33 from members where id = pg_temp.m('FriendC')), 'REFERRALS: ... but the friend still gets 3 extra days (monthly plan = 33 days)');
update pk_settings set value = '5' where key = 'referral_monthly_cap';

-- An inviter who does not pay (a woman) still has her reward recorded; a banned inviter earns nothing.
select pg_temp.confirm(pg_temp.pay('FriendD', 'weekly', '72666666'));
select t_assert((select status = 'rewarded' from referral_rewards where invited_id = pg_temp.m('FriendD')), 'REFERRALS: an inviter who messages free still gets the reward recorded');
update members set banned = true where id = pg_temp.m('RefTwo');
select pg_temp.confirm(pg_temp.pay('FriendE', 'weekly', '72777777'));
select t_assert((select status = 'not_eligible' and inviter_days = 0 and welcome_days = 0 from referral_rewards where invited_id = pg_temp.m('FriendE')), 'REFERRALS: a banned inviter earns nothing');
update members set banned = false where id = pg_temp.m('RefTwo');

-- What members can see and do.
begin; select set_config('request.jwt.claim.sub', (select user_id::text from members where id = pg_temp.m('RefOne')), true); set local role authenticated;
select t_assert((select friends_joined = 3 and friends_subscribed = 3 and rewards_earned = 1 and days_earned = 7
                        and reward_days = 7 and welcome_days = 3 and earns_free_days from my_referral_rewards()),
                'REFERRALS: the inviter sees friends joined, friends subscribed and free days earned');
select t_denied('select * from referral_rewards', 'REFERRALS: members cannot read the rewards table');
select t_denied('insert into referral_rewards (inviter_id, invited_id, status, inviter_days) values (pk_my_member_id(), pk_my_member_id(), ''rewarded'', 999)', 'REFERRALS: members cannot write rewards');
select t_denied('update members set free_until = now() + interval ''1 year'' where user_id = auth.uid()', 'REFERRALS: members still cannot give themselves free days');
commit;
begin; select set_config('request.jwt.claim.sub', (select user_id::text from members where id = pg_temp.m('RefTwo')), true); set local role authenticated;
select t_assert((select not earns_free_days and rewards_earned = 1 from my_referral_rewards()), 'REFERRALS: a member who messages free is told free days are not needed');
commit;

-- Rerunning the file keeps every reward and setting.
set client_min_messages = warning;
\i supabase/referral_rewards.sql
set client_min_messages = notice;
select t_assert((select count(*) = 5 from referral_rewards), 'REFERRALS: rerunning the file keeps every recorded reward');

-- The documented undo switches rewards off.
begin;
drop trigger referral_reward_on_payment on member_payments;
update members set invited_by = pg_temp.m('RefOne') where id = pg_temp.m('Loner');
delete from referral_rewards where invited_id = pg_temp.m('Loner');
select pg_temp.confirm(pg_temp.pay('Loner', 'weekly', '72888888'));
select t_assert(not exists (select 1 from referral_rewards where invited_id = pg_temp.m('Loner')), 'REFERRALS: the documented undo stops new rewards');
rollback;
