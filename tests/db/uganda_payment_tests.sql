-- Behavioural tests for supabase/uganda_payments.sql (synthetic data only).
\set ON_ERROR_STOP 1
\set QUIET 1
select t_assert((select bool_and(free_until > now() + interval '6 days 23 hours') from members where location = 'Uganda'), 'UGANDA: members already in Uganda get 7 free days first');
select t_assert((select bool_and(pays_for_messages) from members where location = 'Uganda' and gender = 'Man' and not coalesce(is_test_account, false)), 'UGANDA: men in Uganda pay for messages');
select t_assert((select not bool_or(pays_for_messages) from members where location = 'Uganda' and gender = 'Woman'), 'UGANDA: women in Uganda message free');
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
