-- Behavioural tests for the founder welcome (founder_welcome.sql) and for replies to the founder
-- being free (member_subscriptions.sql). Synthetic data only; rolled back at the end.
\set ON_ERROR_STOP 1
\set QUIET 1
begin;
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('7e1c0000-0000-4000-8000-000000000001', 'founder-w@test.invalid', now(),
  '{"profile_type":"member_registration","first_name":"Pike","age":40,"gender":"Man","location":"Uganda","city":"Gulu","relationship_goal":"Marriage","bio":"x"}');
update members set id = '0bf5a032-1880-42d1-88eb-5a0809514e8d', is_official = true, approved = true, pays_for_messages = false
 where user_id = '7e1c0000-0000-4000-8000-000000000001';
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('7e1c0000-0000-4000-8000-000000000002', 'wkabo@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Kabo","age":30,"gender":"Man","location":"Botswana","city":"Maun","relationship_goal":"Marriage","bio":"x"}'),
 ('7e1c0000-0000-4000-8000-000000000003', 'wjuma@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Juma","age":30,"gender":"Man","location":"Kenya","city":"Nairobi","relationship_goal":"Marriage","bio":"x"}'),
 ('7e1c0000-0000-4000-8000-000000000004', 'wnaledi@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Naledi","age":28,"gender":"Woman","location":"Botswana","city":"Maun","relationship_goal":"Marriage","bio":"x"}');
create function pg_temp.wid(n text) returns uuid language sql as $$
  select id from members where first_name = n and user_id::text like '7e1c0000-%' $$;
create function pg_temp.welcome(n text) returns text language sql as $$
  select body from member_messages where sender_member_id = '0bf5a032-1880-42d1-88eb-5a0809514e8d' and recipient_member_id = pg_temp.wid(n) $$;

select t_assert(pg_temp.welcome('Kabo') like 'Hi Kabo, welcome to P.K Connect!%'
                and pg_temp.welcome('Kabo') like '%Ladies here can''t see that you''re interested until you write to them%'
                and pg_temp.welcome('Kabo') like '%Your first 3 messages are free. Replying to me is always free.%'
                and pg_temp.welcome('Kabo') like '%[INSTALL-APP]', 'WELCOME: a man in Botswana is told to write to the ladies, and that his first 3 messages are free');
select t_assert(pg_temp.welcome('Juma') like '%Ladies here can''t see%' and pg_temp.welcome('Juma') not like '%free%',
                'WELCOME: a man where messaging is free is told to write, without the free-messages line');
select t_assert(pg_temp.welcome('Naledi') like '%Don''t wait to be found%' and pg_temp.welcome('Naledi') not like '%Ladies here%',
                'WELCOME: a woman is told not to wait to be found');

update members set approved = true, free_until = null, paid_until = null where user_id::text like '7e1c0000-%';
insert into member_messages (sender_member_id, recipient_member_id, body)
select pg_temp.wid('Kabo'), '0bf5a032-1880-42d1-88eb-5a0809514e8d', 'Thank you Pike ' || g from generate_series(1, 4) g;
select t_assert(pk_free_messages_left(pg_temp.wid('Kabo')) = 3, 'FREE: replying to the founder does not use up free messages');
insert into member_messages (sender_member_id, recipient_member_id, body)
select pg_temp.wid('Kabo'), pg_temp.wid('Naledi'), 'Dumela Naledi ' || g from generate_series(1, 3) g;
select t_assert(pk_free_messages_left(pg_temp.wid('Kabo')) = 0, 'FREE: three messages to a lady use the three free messages');
select t_denied('insert into member_messages (sender_member_id, recipient_member_id, body) values ('''
                || pg_temp.wid('Kabo') || ''', ''' || pg_temp.wid('Naledi') || ''', ''a fourth'')',
                'FREE: after that, writing to a lady needs a subscription');
insert into member_messages (sender_member_id, recipient_member_id, body)
values (pg_temp.wid('Kabo'), '0bf5a032-1880-42d1-88eb-5a0809514e8d', 'Pike, how do I pay?');
select t_assert(true, 'FREE: he can still ask the founder for help without a subscription');
rollback;
