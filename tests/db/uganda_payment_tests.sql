-- Behavioural tests for supabase/uganda_payments.sql (synthetic data only).
\set ON_ERROR_STOP 1
\set QUIET 1
select t_assert((select bool_and(pays_for_messages) from members where location = 'Uganda' and not payment_exempt), 'UGANDA: everyone in Uganda (women and men) pays for messages');
select t_assert((select bool_and(coalesce(free_until, now()) <= now() + interval '1 minute') from members where location = 'Uganda'), 'UGANDA: the earlier 7 free days end when the new rule starts');
select t_assert((select bool_and(free_messages_from is not null) from members where location = 'Uganda'), 'UGANDA: free messages are counted from when the new rule starts');
-- An existing member who had already sent many messages gets 3 more free from now.
select set_config('t.ugw', (select id::text from members where location = 'Uganda' and gender = 'Woman' and approved and user_id is not null and not payment_exempt limit 1), false);
select t_assert(pk_free_messages_left(current_setting('t.ugw')::uuid) = 3, 'UGANDA: an existing woman has 3 free messages from now');

-- JoJo and Flavia never pay: set up as if they were members when the rule started.
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('b1b1b1b1-0000-4000-8000-000000000021', 'joanadong90@gmail.com', now(), '{"profile_type":"member_registration","first_name":"Joan","age":30,"gender":"Woman","location":"Uganda","city":"Kampala","relationship_goal":"Marriage","bio":"x"}'),
 ('b1b1b1b1-0000-4000-8000-000000000022', 'ug-flavia@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Flavia","age":29,"gender":"Woman","location":"Uganda","city":"Kampala","relationship_goal":"Marriage","bio":"x"}');
update members set approved = true where user_id::text in ('b1b1b1b1-0000-4000-8000-000000000021', 'b1b1b1b1-0000-4000-8000-000000000022');
delete from pk_settings where key = 'uganda_everyone_pays_at';
set client_min_messages = warning;
\i supabase/uganda_payments.sql
set client_min_messages = notice;
select t_assert((select bool_and(payment_exempt) from members where user_id::text in ('b1b1b1b1-0000-4000-8000-000000000021', 'b1b1b1b1-0000-4000-8000-000000000022')),
  'UGANDA: JoJo (joanadong90@gmail.com) and Flavia are marked as never paying');
set session_replication_role = replica;
insert into member_messages (sender_member_id, recipient_member_id, body)
select (select id from members where user_id = 'b1b1b1b1-0000-4000-8000-000000000022'), current_setting('t.ugw')::uuid, 'hi ' || g from generate_series(1, 5) g;
set session_replication_role = origin;
select t_assert(not pk_must_pay((select id from members where user_id = 'b1b1b1b1-0000-4000-8000-000000000022')), 'UGANDA: Flavia keeps chatting after 5 messages');
select t_assert(pk_free_messages_left(current_setting('t.ugw')::uuid) = 3, 'UGANDA: rerunning the switch does not reset anyone else');
select t_assert((select value ? 'Uganda' from pk_settings where key = 'payment_countries'), 'UGANDA: is a payment country');
select t_assert((select count(*) = 1 from pk_settings where key = 'uganda_payments_started_at'), 'UGANDA: switched on once, even after rerunning the file');
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('b1b1b1b1-0000-4000-8000-000000000001', 'ug-okello@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Okello","age":32,"gender":"Man","location":"Uganda","city":"Gulu","relationship_goal":"Marriage","bio":"x"}');
update members set approved = true where user_id = 'b1b1b1b1-0000-4000-8000-000000000001';
begin; select set_config('request.jwt.claim.sub', 'b1b1b1b1-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert((select must_pay = false and free_messages_left = 3 and free_until is null and pay_country = 'Uganda' and pay_symbol = 'UGX '
                    and price_weekly = 3000 and price_monthly = 8000 and price_premium is null and pay_method = 'MTN MoMo Pay'
                    and payee_name = 'JOAN' and payee_number = '25591905' and pay_merchant from my_subscription()),
  'UGANDA: a new man sees UGX 3,000 / 8,000 by MTN MoMo Pay, merchant code 25591905, after 3 free messages');
select t_assert((select submit_member_payment('weekly', '45691106027', '0772 123 456') is not null), 'UGANDA: he can report a MoMo payment');
commit;
select t_assert((select amount = 3000 and currency = 'UGX' and country = 'Uganda' from member_payments where reference = '45691106027'), 'UGANDA: the payment is UGX 3,000, marked Uganda');
select t_assert((select value ? 'Uganda' from pk_settings where key = 'payment_helper_countries'), 'UGANDA: has a place for its own payment helper');

-- "Chat first, check later" -------------------------------------------------------------------
select t_assert((select (value -> 'Uganda' ->> 'instant_access')::boolean from pk_settings where key = 'payment_plans'), 'INSTANT: switched on for Uganda');
-- Okello has used his free messages and reported a payment above.
update members set free_until = null, paid_until = null where user_id = 'b1b1b1b1-0000-4000-8000-000000000001';
select set_config('t.ok', (select id::text from members where user_id = 'b1b1b1b1-0000-4000-8000-000000000001'), false);
select set_config('t.ok_pay', (select id::text from member_payments where reference = '45691106027'), false);
select t_assert((select provisional_until between now() + interval '23 hours 59 minutes' and now() + interval '24 hours 1 minute' from member_payments where reference = '45691106027'),
  'INSTANT: a reported payment gives up to 24 hours of chatting');
set session_replication_role = replica;
insert into member_messages (sender_member_id, recipient_member_id, body)
select current_setting('t.ok')::uuid, w.id, 'x' from (select id from members where location = 'Uganda' and gender = 'Woman' and approved limit 1) w cross join generate_series(1, 3);
set session_replication_role = origin;
select t_assert(not pk_must_pay(current_setting('t.ok')::uuid), 'INSTANT: he can chat while the payment is checked');
begin; select set_config('request.jwt.claim.sub', 'b1b1b1b1-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert((select instant_until > now() and not must_pay from my_subscription()), 'INSTANT: and is told so');
commit;
begin; set local role service_role;
select pk_reject_member_payment(current_setting('t.ok_pay')::uuid, 'Not found');
commit;
select t_assert(pk_must_pay(current_setting('t.ok')::uuid), 'INSTANT: "not found" stops chatting straight away');
begin; select set_config('request.jwt.claim.sub', 'b1b1b1b1-0000-4000-8000-000000000001', true); set local role authenticated;
select set_config('t.ok_pay2', submit_member_payment('weekly', '45691109999', '0772 123 456')::text, false);
commit;
select t_assert((select provisional_until is null from member_payments where reference = '45691109999'), 'INSTANT: after a "not found", the next payment waits for confirmation');
select t_assert(pk_must_pay(current_setting('t.ok')::uuid), 'INSTANT: so he cannot chat until it is confirmed');
begin; set local role service_role;
select pk_confirm_member_payment(current_setting('t.ok_pay2')::uuid);
commit;
select t_assert(not pk_must_pay(current_setting('t.ok')::uuid), 'INSTANT: once confirmed he chats with his full subscription');
select t_assert((select provisional_until is null from member_payments p join members m on m.id = p.member_id
                  where m.location = 'Botswana' and p.created_at > now() - interval '1 hour' limit 1) is not false,
  'INSTANT: other countries are not affected');

-- Two ways to pay in Uganda: MTN MoMo Pay and Airtel Money Pay -------------------------------
select t_assert((select jsonb_array_length(value -> 'Uganda' -> 'options') = 2 from pk_settings where key = 'payment_plans'), 'AIRTEL: Uganda offers two payment options');
update members set paid_until = null where user_id = 'b1b1b1b1-0000-4000-8000-000000000001';
begin; select set_config('request.jwt.claim.sub', 'b1b1b1b1-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert((select pay_options -> 1 ->> 'method' = 'Airtel Money Pay' and pay_options -> 1 ->> 'payee_number' = '7336556'
                    and pay_options -> 1 ->> 'dial' = '*185#' and pay_options -> 0 ->> 'payee_number' = '25591905' from my_subscription()),
  'AIRTEL: members see Airtel Money Pay, merchant 7336556, dial *185#, next to MTN');
select t_assert((select submit_member_payment('monthly', 'AT1234567', '0752 111 222', 'Airtel Money Pay') is not null), 'AIRTEL: a member can report an Airtel payment');
select t_denied('select submit_member_payment(''weekly'', ''XY998877'', ''0752111222'', ''Bitcoin'')', 'AIRTEL: only the country''s own options are accepted');
commit;
select t_assert((select pay_method = 'Airtel Money Pay' and amount = 8000 from member_payments where reference = 'AT1234567'), 'AIRTEL: the payment records Airtel Money Pay, so the helper checks the right SMS');
begin; select set_config('request.jwt.claim.sub', 'b1b1b1b1-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert((select submit_member_payment('weekly', 'MM7766554', '0772 123 456') is not null), 'AIRTEL: without a choice, the first option (MTN) is used');
commit;
select t_assert((select pay_method = 'MTN MoMo Pay' from member_payments where reference = 'MM7766554'), 'AIRTEL: and recorded as MTN MoMo Pay');
