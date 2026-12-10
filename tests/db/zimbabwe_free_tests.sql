-- Behavioural tests for supabase/zimbabwe_free.sql (synthetic data only).
\set ON_ERROR_STOP 1
\set QUIET 1
update pk_settings set value = jsonb_set(jsonb_set(value, '{Zimbabwe}', '["ernest@test.invalid"]'), '{Botswana}', '["oteng@test.invalid"]') where key = 'payment_helper_countries';
select set_config('t.zw', (select id::text from members where location = 'Zimbabwe' and approved and user_id is not null limit 1), false);
update members set pays_for_messages = true where id = current_setting('t.zw')::uuid;
set session_replication_role = replica;
insert into member_messages (sender_member_id, recipient_member_id, body)
select current_setting('t.zw')::uuid, (select id from members where id <> current_setting('t.zw')::uuid and not is_official and approved limit 1), 'hi ' || g
  from generate_series(1, 5) g;
set session_replication_role = origin;
update members set paid_until = null, free_until = null where id = current_setting('t.zw')::uuid;
select t_assert(pk_must_pay(current_setting('t.zw')::uuid), 'ZIMBABWE FREE: before, a Zimbabwe member with no free messages left must pay');
set client_min_messages = warning;
\i supabase/zimbabwe_free.sql
\i supabase/zimbabwe_free.sql
set client_min_messages = notice;
select t_assert(not pk_must_pay(current_setting('t.zw')::uuid), 'ZIMBABWE FREE: after, the same member chats free');
select t_assert(not (select value ? 'Zimbabwe' from pk_settings where key = 'payment_countries'), 'ZIMBABWE FREE: no longer a payment country');
select t_assert((select value -> 'Zimbabwe' = '[]'::jsonb from pk_settings where key = 'payment_helper_countries'), 'ZIMBABWE FREE: Ernest is no longer the Zimbabwe helper');
select t_assert((select value ? 'Botswana' and value ? 'Uganda' from pk_settings where key = 'payment_countries'), 'ZIMBABWE FREE: Botswana and Uganda still take payments');
select t_assert((select value -> 'Botswana' = '["oteng@test.invalid"]'::jsonb from pk_settings where key = 'payment_helper_countries'), 'ZIMBABWE FREE: other helpers are untouched');
select t_assert(not pk_pays_for('Man', 'Zimbabwe'), 'ZIMBABWE FREE: new members in Zimbabwe message free');
select t_assert(pk_pays_for('Woman', 'Uganda'), 'ZIMBABWE FREE: Uganda still pays');
