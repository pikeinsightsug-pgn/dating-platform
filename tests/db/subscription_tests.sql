-- Behavioural tests for supabase/member_subscriptions.sql (synthetic data only).
\set ON_ERROR_STOP 1
\set QUIET 1
create function pg_temp.seed(n integer) returns uuid language sql as $$
  select id from public.members where first_name = 'Seed' || n
$$;

-- First apply ------------------------------------------------------------------------------
select t_assert((select pays_for_messages from members where id = pg_temp.seed(1)), 'SUBSCRIPTIONS: even the very first man in Botswana pays (the first 100 are not exempt)');
select t_assert((select pays_for_messages from members where id = pg_temp.seed(101)), 'SUBSCRIPTIONS: a later man in Botswana pays for messages');
select t_assert((select not pays_for_messages from members where id = pg_temp.seed(102)), 'SUBSCRIPTIONS: a woman never pays');
select t_assert((select not pays_for_messages from members where id = pg_temp.seed(103)), 'SUBSCRIPTIONS: a man outside the payment countries does not pay yet');
select t_assert((select bool_and(free_until between now() + interval '6 days 23 hours' and now() + interval '7 days 1 minute') from members where first_name like 'Seed%'), 'SUBSCRIPTIONS: everyone already here when payments start gets 7 free days');
select t_assert(not pk_must_pay(pg_temp.seed(1)) and not pk_must_pay(pg_temp.seed(101)), 'SUBSCRIPTIONS: during the 7 free days nobody is asked to pay');
select t_assert((select count(*) = 1 from pk_settings where key = 'payments_started_at'), 'SUBSCRIPTIONS: rerunning the file does not restart the free days');

-- Upgrading from the earlier version, where the first 100 messaged free: a founding man who
-- was exempt now pays too, after 7 free days counted from the update.
update members set founding_member = true, pays_for_messages = false, free_until = null where id = pg_temp.seed(1);
delete from pk_settings where key = 'founding_members_pay';
\set QUIET 1
set client_min_messages = warning;
\i supabase/member_subscriptions.sql
\i supabase/member_subscriptions.sql
set client_min_messages = notice;
select t_assert((select pays_for_messages and free_until between now() + interval '6 days 23 hours' and now() + interval '7 days 1 minute' from members where id = pg_temp.seed(1)), 'SUBSCRIPTIONS: after the update, a founding man pays too, after 7 free days');
select t_assert((select free_until < now() + interval '7 days 1 minute' from members where id = pg_temp.seed(1)), 'SUBSCRIPTIONS: rerunning the update does not keep adding free days');

-- New members after payments start ---------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('5b5b5b5b-0000-4000-8000-000000000001', 'sub-kgosi@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Kgosi","age":31,"gender":"Man","location":"Botswana","city":"Gaborone","relationship_goal":"Marriage","bio":"x"}'),
 ('5b5b5b5b-0000-4000-8000-000000000002', 'sub-naledi@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Naledi","age":28,"gender":"Woman","location":"Botswana","city":"Gaborone","relationship_goal":"Marriage","bio":"x"}'),
 ('5b5b5b5b-0000-4000-8000-000000000003', 'sub-chanda@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Chanda","age":33,"gender":"Man","location":"Zambia","city":"Lusaka","relationship_goal":"Marriage","bio":"x"}'),
 ('5b5b5b5b-0000-4000-8000-000000000004', 'sub-tumelo@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Tumelo","age":35,"gender":"Man","location":"Botswana","city":"Maun","relationship_goal":"Marriage","bio":"x"}');
update members set approved = true, created_at = now() - interval '10 days' where user_id::text like '5b5b5b5b-%';
create function pg_temp.sub(n integer) returns uuid language sql as $$
  select id from public.members where user_id = ('5b5b5b5b-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;
select set_config('t.kgosi', pg_temp.sub(1)::text, false), set_config('t.naledi', pg_temp.sub(2)::text, false),
       set_config('t.chanda', pg_temp.sub(3)::text, false), set_config('t.tumelo', pg_temp.sub(4)::text, false);
select t_assert((select pays_for_messages and free_until is null from members where id = pg_temp.sub(1)), 'SUBSCRIPTIONS: a new man in Botswana pays from the start (no free days)');

begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert((select not must_pay and free_messages_left = 3 from my_subscription()), 'SUBSCRIPTIONS: a new man in Botswana starts with 3 free messages');
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.naledi')::uuid, 'Hello Naledi')), 'SUBSCRIPTIONS: free message 1 is sent');
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.naledi')::uuid, 'How is your week going?')), 'SUBSCRIPTIONS: free message 2 is sent');
select t_assert((select free_messages_left = 1 and not must_pay from my_subscription()), 'SUBSCRIPTIONS: he can see how many free messages are left');
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.naledi')::uuid, 'Would love to chat more')), 'SUBSCRIPTIONS: free message 3 is sent');
select t_denied('select send_member_message(''' || current_setting('t.naledi') || '''::uuid, ''Hello again'')', 'SUBSCRIPTIONS: after 3 free messages he must subscribe to send more');
select t_assert((select must_pay and pays_for_messages and pending_payments = 0 and free_messages_left = 0 from my_subscription()), 'SUBSCRIPTIONS: the member can see that he needs a subscription');
select t_denied('update members set paid_until = now() + interval ''1 year'' where user_id = auth.uid()', 'SUBSCRIPTIONS: a member cannot give himself paid time');
select t_denied('update members set free_until = now() + interval ''1 year'' where user_id = auth.uid()', 'SUBSCRIPTIONS: a member cannot give himself free time');
select t_denied('update members set pays_for_messages = false where user_id = auth.uid()', 'SUBSCRIPTIONS: a member cannot switch off paying');
select t_denied('select pk_confirm_member_payment(gen_random_uuid())', 'SUBSCRIPTIONS: a member cannot confirm payments');
commit;
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000001', true); set local role authenticated;
update members set gender = 'Woman' where user_id = auth.uid();
select t_denied('select send_member_message(''' || current_setting('t.naledi') || '''::uuid, ''Hi'')', 'SUBSCRIPTIONS: changing his gender to Woman does not avoid paying');
update members set gender = 'Man', location = 'Zambia' where user_id = auth.uid();
select t_denied('select send_member_message(''' || current_setting('t.naledi') || '''::uuid, ''Hi'')', 'SUBSCRIPTIONS: moving his profile to another country does not avoid paying');
update members set location = 'Botswana' where user_id = auth.uid();
commit;

begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000002', true); set local role authenticated;
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.kgosi')::uuid, 'Hello Kgosi')), 'SUBSCRIPTIONS: women send messages free');
select t_assert((select not must_pay and not pays_for_messages from my_subscription()), 'SUBSCRIPTIONS: a woman is told she does not need to pay');
commit;
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000003', true); set local role authenticated;
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.naledi')::uuid, 'Hello from Lusaka')), 'SUBSCRIPTIONS: a man outside the payment countries sends free');
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.naledi')::uuid, 'Lusaka is lovely this time of year')), 'SUBSCRIPTIONS: ... as many messages as he likes');
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.naledi')::uuid, 'Have you ever visited Zambia?')), 'SUBSCRIPTIONS: ... still free outside Botswana');
select t_assert((select free_messages_left = 0 from my_subscription()), 'SUBSCRIPTIONS: messages sent from elsewhere use up the 3 free ones too');
update members set location = 'Botswana' where user_id = auth.uid();
select t_denied('select send_member_message(''' || current_setting('t.naledi') || '''::uuid, ''Hi again'')', 'SUBSCRIPTIONS: a man who moves his profile to Botswana starts paying');
commit;

-- Profiles inserted with paid or founding status are corrected.
insert into members (first_name, age, gender, location, city, relationship_goal, bio, founding_member, paid_until, free_until)
values ('Sneaky', 30, 'Man', 'Botswana', 'Gaborone', 'Marriage', 'x', true, now() + interval '1 year', now() + interval '1 year');
select t_assert((select not founding_member and paid_until is null and free_until is null and pays_for_messages from members where first_name = 'Sneaky'), 'SUBSCRIPTIONS: a new profile cannot arrive with paid or free time');

-- Reporting a payment ------------------------------------------------------------------------
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000001', true); set local role authenticated;
select t_denied('select submit_member_payment(''daily'', ''ABC12345'', ''72000001'')', 'SUBSCRIPTIONS: only the weekly and monthly plans exist');
select t_denied('select submit_member_payment(''weekly'', ''x'', ''72000001'')', 'SUBSCRIPTIONS: a missing transaction ID is refused');
select t_denied('select submit_member_payment(''weekly'', ''ABC12345'', ''call me'')', 'SUBSCRIPTIONS: a missing phone number is refused');
select set_config('t.pay1', submit_member_payment('weekly', ' pp241128.1234.a00001 ', '72 000 001')::text, true);
select t_denied('select submit_member_payment(''monthly'', ''PP241128.1234.A00001'', ''72000001'')', 'SUBSCRIPTIONS: the same transaction ID cannot be used twice');
select set_config('t.pay2', submit_member_payment('monthly', 'PP241128.1234.A00002', '72000001')::text, false);
select t_assert((select count(*) = 2 and bool_and(status = 'pending') from member_payments), 'SUBSCRIPTIONS: the member sees his own payments, waiting to be confirmed');
select t_assert((select reference = 'PP241128.1234.A00001' and payer_phone = '72000001' and amount_pula = 10 from member_payments where plan = 'weekly'), 'SUBSCRIPTIONS: the ID and phone are tidied and the price is set by the plan');
select t_assert((select pending_payments = 2 and must_pay from my_subscription()), 'SUBSCRIPTIONS: a reported payment does not unlock messages until the owner confirms it');
commit;
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000002', true); set local role authenticated;
select t_assert((select count(*) = 0 from member_payments), 'SUBSCRIPTIONS: members cannot see other people''s payments');
select t_denied('insert into member_payments (member_id, plan, amount_pula, reference, payer_phone, status) values (''' || current_setting('t.naledi') || '''::uuid, ''monthly'', 30, ''FAKE1234'', ''72000002'', ''confirmed'')', 'SUBSCRIPTIONS: a member cannot write a confirmed payment directly');
commit;

-- The owner confirms (through the Edge Function, which uses the service role).
select set_config('t.pay1', (select id::text from member_payments where plan = 'weekly'), false);
begin; set local role service_role;
select t_assert((select paid_until between now() + interval '6 days 23 hours' and now() + interval '7 days 1 minute' from pk_confirm_member_payment(current_setting('t.pay1')::uuid)), 'SUBSCRIPTIONS: confirming a weekly payment gives 7 days');
select t_denied('select pk_confirm_member_payment(''' || current_setting('t.pay1') || '''::uuid)', 'SUBSCRIPTIONS: a payment cannot be confirmed twice');
select t_assert((select paid_until between now() + interval '36 days 23 hours' and now() + interval '37 days 1 minute' from pk_confirm_member_payment(current_setting('t.pay2')::uuid)), 'SUBSCRIPTIONS: a second payment adds its 30 days on top of the time left');
commit;
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.naledi')::uuid, 'Thank you Naledi')), 'SUBSCRIPTIONS: after the owner confirms, he can send messages');
select set_config('t.pay3', submit_member_payment('weekly', 'PP241128.1234.A00003', '72000001')::text, false);
commit;
begin; set local role service_role;
select pk_reject_member_payment(current_setting('t.pay3')::uuid, 'Not found on the Orange Money phone');
select t_assert((select status = 'rejected' and owner_note like 'Not found%' from member_payments where id = current_setting('t.pay3')::uuid), 'SUBSCRIPTIONS: the owner can reject a payment that did not arrive');
commit;

-- When the subscription runs out, sending stops again.
update members set paid_until = now() - interval '1 minute' where id = pg_temp.sub(1);
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000001', true); set local role authenticated;
select t_denied('select send_member_message(''' || current_setting('t.naledi') || '''::uuid, ''Still there?'')', 'SUBSCRIPTIONS: when the paid time ends he must renew to send');
commit;

-- The founder account and the owner's test accounts never pay.
update members set is_official = true where id = pg_temp.sub(4);
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000004', true); set local role authenticated;
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.naledi')::uuid, 'Welcome to P.K CONNECT')), 'SUBSCRIPTIONS: the official founder account never pays');
commit;
update members set is_official = false, is_test_account = true where id = pg_temp.sub(4);
select t_assert(not pk_must_pay(pg_temp.sub(4)), 'SUBSCRIPTIONS: the owner''s test accounts never pay');

-- Switching paid messaging off removes the check (the owner's documented undo).
begin;
drop trigger require_message_subscription on member_messages;
select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.naledi')::uuid, 'Free again')), 'SUBSCRIPTIONS: the documented undo makes messaging free again');
rollback;

-- Zimbabwe: everyone pays (women and men), $1 / 7 days or $2 / 30 days by EcoCash ---------------
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('5b5b5b5b-0000-4000-8000-000000000011', 'zw-rudo@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Rudo","age":27,"gender":"Woman","location":"Zimbabwe","city":"Harare","relationship_goal":"Marriage","bio":"x"}'),
 ('5b5b5b5b-0000-4000-8000-000000000012', 'zw-tafadzwa@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Tafadzwa","age":32,"gender":"Man","location":"Zimbabwe","city":"Bulawayo","relationship_goal":"Marriage","bio":"x"}');
update members set approved = true, created_at = now() - interval '10 days' where user_id::text in ('5b5b5b5b-0000-4000-8000-000000000011', '5b5b5b5b-0000-4000-8000-000000000012');
select set_config('t.rudo', (select id::text from members where user_id = '5b5b5b5b-0000-4000-8000-000000000011'), false),
       set_config('t.tafadzwa', (select id::text from members where user_id = '5b5b5b5b-0000-4000-8000-000000000012'), false);
select t_assert((select pk_settings.value ? 'Zimbabwe' from pk_settings where key = 'payment_countries'), 'ZIMBABWE: is a payment country');
select t_assert((select bool_and(pays_for_messages and free_until is null) from members where id in (current_setting('t.rudo')::uuid, current_setting('t.tafadzwa')::uuid)),
  'ZIMBABWE: women and men both pay, with no free days');

begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000011', true); set local role authenticated;
select t_assert((select pay_country = 'Zimbabwe' and pay_symbol = '$' and price_weekly = 1 and price_monthly = 2 and price_premium is null
                    and pay_method = 'EcoCash' and payee_name = 'Ernest Mutambashora' and payee_number = '+263 77 257 0410'
                    and free_messages_left = 3 and not premium_available from my_subscription()),
  'ZIMBABWE: she sees $1 / $2 by EcoCash to Ernest Mutambashora, 3 free messages, no separate Premium');
select send_member_message(current_setting('t.tafadzwa')::uuid, m) from unnest(array['Hi Tafadzwa', 'How is Bulawayo?', 'Nice to meet you']) m;
select t_denied('select send_member_message(''' || current_setting('t.tafadzwa') || '''::uuid, ''Hello again'')', 'ZIMBABWE: after 3 free messages a woman must subscribe too');
select t_denied('select submit_member_payment(''premium'', ''MP241206.1200.Z00001'', ''0772000001'')', 'ZIMBABWE: there is no separate Premium plan');
select set_config('t.zpay', submit_member_payment('weekly', 'MP241206.1200.Z00002', '+263 77 200 0001')::text, false);
commit;
select t_assert((select amount = 1 and currency = 'USD' and country = 'Zimbabwe' and amount_pula is null from member_payments where reference = 'MP241206.1200.Z00002'),
  'ZIMBABWE: the payment is $1 in US dollars, marked Zimbabwe');
begin; set local role service_role;
select pk_confirm_member_payment(current_setting('t.zpay')::uuid);
commit;
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000011', true); set local role authenticated;
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.tafadzwa')::uuid, 'Back again!')), 'ZIMBABWE: after confirmation she can send messages');
select t_assert((select is_premium from my_subscription()), 'ZIMBABWE: the subscription includes Premium');
commit;
select t_assert(not pk_premium_locked(current_setting('t.tafadzwa')::uuid), 'ZIMBABWE: who liked you is never locked in Zimbabwe');
select t_assert((select amount = 10 and currency = 'BWP' and country = 'Botswana' from member_payments where reference = 'PP241128.1234.A00001'), 'BOTSWANA: earlier payments keep their amount, now with currency and country');
select t_assert((select (value -> 'Botswana') is not null and (value -> 'Zimbabwe') is not null and not exists (select 1 from pk_settings where key = 'payment_helpers')
                 from pk_settings where key = 'payment_helper_countries'), 'HELPERS: helpers are kept per country');

-- Short transaction IDs: the last 6 characters are enough -------------------------------------
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000012', true); set local role authenticated;
select t_assert((select submit_member_payment('weekly', 'z77777', '0772 999 001') is not null), 'SHORT ID: a member may type just the last 6 characters');
select t_denied('select submit_member_payment(''weekly'', ''MP241207.0900.Z77777'', ''0772999001'')', 'SHORT ID: the same payment cannot then be reported again with the full ID from the same phone');
select t_denied('select submit_member_payment(''weekly'', ''Z77777'', ''0772999001'')', 'SHORT ID: nor with the same short code from the same phone');
commit;
begin; select set_config('request.jwt.claim.sub', '5b5b5b5b-0000-4000-8000-000000000011', true); set local role authenticated;
select t_assert((select submit_member_payment('weekly', 'Z77777', '0773 555 222') is not null), 'SHORT ID: another person''s payment may end with the same 6 characters');
select t_denied('select submit_member_payment(''weekly'', ''MP241206.1200.Z00002'', ''0773555222'')', 'SHORT ID: a full ID already used by someone else is still refused');
commit;
