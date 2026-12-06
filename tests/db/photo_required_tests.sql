-- Behavioural tests for supabase/photo_required.sql (synthetic data only).
\set ON_ERROR_STOP 1
\set QUIET 1
select t_assert((select (value #>> '{}')::timestamptz <= now() from pk_settings where key = 'photo_required_from'), 'PHOTO: new members from now on need a photo');
-- An "old" member (joined before the rule) and two new members, all in Uganda (no payments).
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('9e9e9e9e-0000-4000-8000-000000000001', 'ph-old@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Akello","age":30,"gender":"Woman","location":"Uganda","city":"Gulu","relationship_goal":"Marriage","bio":"x"}'),
 ('9e9e9e9e-0000-4000-8000-000000000002', 'ph-new@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Okello","age":31,"gender":"Man","location":"Uganda","city":"Lira","relationship_goal":"Marriage","bio":"x"}'),
 ('9e9e9e9e-0000-4000-8000-000000000003', 'ph-friend@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Apio","age":28,"gender":"Woman","location":"Uganda","city":"Lira","relationship_goal":"Marriage","bio":"x"}');
update members set approved = true where user_id::text like '9e9e9e9e-%';
update members set created_at = (select (value #>> '{}')::timestamptz from pk_settings where key = 'photo_required_from') - interval '1 day'
 where user_id = '9e9e9e9e-0000-4000-8000-000000000001';
select set_config('t.apio', (select id::text from members where user_id = '9e9e9e9e-0000-4000-8000-000000000003'), false);
select set_config('t.okello', (select id::text from members where user_id = '9e9e9e9e-0000-4000-8000-000000000002'), false);
select set_config('t.official', (select id::text from members where is_official limit 1), false);

begin; select set_config('request.jwt.claim.sub', '9e9e9e9e-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert(not my_photo_required(), 'PHOTO: members who joined before the rule are not asked, even without a photo');
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.apio')::uuid, 'Hello Apio')), 'PHOTO: and they keep chatting');
commit;

begin; select set_config('request.jwt.claim.sub', '9e9e9e9e-0000-4000-8000-000000000002', true); set local role authenticated;
select t_assert(my_photo_required(), 'PHOTO: a new member without a photo is asked for one');
select t_denied('select send_member_message(''' || current_setting('t.apio') || '''::uuid, ''Hello'')', 'PHOTO: a new member without a photo cannot send messages');
select t_denied('select * from browse_member_profiles()', 'PHOTO: a new member without a photo cannot browse Discover');
commit;
begin; select set_config('request.jwt.claim.sub', '9e9e9e9e-0000-4000-8000-000000000002', true); set local role authenticated;
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.official')::uuid, 'I need help adding my photo')), 'PHOTO: he can still write to the founder for help');
insert into storage.objects (bucket_id, name) values ('profile-photos', '9e9e9e9e-0000-4000-8000-000000000002/me.jpg');
update members set profile_photo_url = '9e9e9e9e-0000-4000-8000-000000000002/me.jpg' where user_id = auth.uid();
select t_assert(not my_photo_required(), 'PHOTO: once he adds a photo he is no longer asked');
select t_assert((select count(*) = 1 from send_member_message(current_setting('t.apio')::uuid, 'Hello Apio 😊')), 'PHOTO: and he can send messages');
select t_assert((select count(*) >= 1 from browse_member_profiles()), 'PHOTO: and browse Discover');
commit;
update members set is_test_account = true where user_id = '9e9e9e9e-0000-4000-8000-000000000003';
update members set profile_photo_url = null where user_id = '9e9e9e9e-0000-4000-8000-000000000003';
select t_assert(not pk_photo_required(current_setting('t.apio')::uuid), 'PHOTO: the owner''s test accounts are never asked');
set role anon;
select t_denied('select my_photo_required()', 'PHOTO: visitors cannot call it');
reset role;
-- The owner removes a photo that is not genuine: even a member who joined before the rule must
-- add a new one, and members cannot clear that themselves.
update members set profile_photo_url = null, photo_removed_at = now() where user_id = '9e9e9e9e-0000-4000-8000-000000000001';
begin; select set_config('request.jwt.claim.sub', '9e9e9e9e-0000-4000-8000-000000000001', true); set local role authenticated;
select t_assert(my_photo_required(), 'PHOTO CHECK: a member whose photo the owner removed is asked for a new one');
select t_denied('select send_member_message(''' || current_setting('t.apio') || '''::uuid, ''Hi again'')', 'PHOTO CHECK: and cannot chat until she adds one');
select t_denied('update members set photo_removed_at = null where user_id = auth.uid()', 'PHOTO CHECK: members cannot clear the removal themselves');
select t_denied('update members set photo_reviewed_path = ''x'' where user_id = auth.uid()', 'PHOTO CHECK: or mark their own photo as checked');
insert into storage.objects (bucket_id, name) values ('profile-photos', '9e9e9e9e-0000-4000-8000-000000000001/real.jpg');
update members set profile_photo_url = '9e9e9e9e-0000-4000-8000-000000000001/real.jpg' where user_id = auth.uid();
select t_assert(not my_photo_required(), 'PHOTO CHECK: after adding a new photo she can meet people again');
commit;
