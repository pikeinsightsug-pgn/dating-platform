-- Behavioural tests for supabase/hello_reminders.sql (synthetic data only). Runs inside a
-- transaction that is rolled back, so earlier test members are left as they were.
\set ON_ERROR_STOP 1
\set QUIET 1
begin;
delete from net.sent;
insert into vault.decrypted_secrets values ('brevo_api_key', 'test-key') on conflict (name) do nothing;
insert into vault.decrypted_secrets values ('onesignal_rest_api_key', 'push-key') on conflict (name) do nothing;
-- Earlier test members are set aside so only the people below count.
update members set is_test_account = true;
update unread_email_state set last_photo_reminder_at = null;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
select ('5e110000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid, 'hello' || i || '@test.invalid', now(),
       jsonb_build_object('profile_type', 'member_registration', 'first_name', name, 'age', 30, 'gender', gender,
                          'location', country, 'city', 'Town', 'relationship_goal', 'Marriage', 'bio', 'x')
from (values (1, 'Kabo', 'Man', 'Botswana'), (2, 'Juma', 'Man', 'Kenya'), (3, 'Newman', 'Man', 'Botswana'),
             (4, 'Talker', 'Man', 'Botswana'), (5, 'Polite', 'Man', 'Uganda'), (6, 'Naledi', 'Woman', 'Botswana'),
             (7, 'Founder', 'Man', 'Botswana')) v(i, name, gender, country);
update members set approved = true, is_test_account = false, created_at = now() - interval '3 days'
 where user_id::text like '5e110000-%';
update members set created_at = now() where first_name = 'Newman' and user_id::text like '5e110000-%';
update members set is_official = true where first_name = 'Founder' and user_id::text like '5e110000-%';
create function pg_temp.hid(n text) returns uuid language sql as $$
  select id from members where first_name = n and user_id::text like '5e110000-%' $$;
insert into member_messages (sender_member_id, recipient_member_id, body) values
  (pg_temp.hid('Talker'), pg_temp.hid('Naledi'), 'Hello Naledi'),
  (pg_temp.hid('Founder'), pg_temp.hid('Polite'), 'Welcome!'),
  (pg_temp.hid('Polite'), pg_temp.hid('Founder'), 'Thank you, founder');

select t_assert(send_hello_reminders() = 3, 'HELLO: three men are reminded (Kabo, Juma, and Polite, who only replied to the founder)');
select t_assert((select count(*) = 3 from net.sent where url like '%brevo%'), 'HELLO: three emails');
select t_assert((select count(*) = 3 from net.sent where url like '%onesignal%'), 'HELLO: three phone notifications');
select t_assert(not exists (select 1 from net.sent where body::text like '%hello3@%' or body::text like '%hello4@%' or body::text like '%hello6@%'),
                'HELLO: not the man who joined today, the man who already wrote, or a woman');
select t_assert((select body->>'htmlContent' like '%Your first 3 messages are free%' and body->>'htmlContent' like '%discover.html%'
                        and body->>'htmlContent' like '%unsubscribe.html?t=%' and body->>'subject' like 'Kabo, the ladies%'
                 from net.sent where body->'to'->0->>'email' = 'hello1@test.invalid'),
                'HELLO: Kabo (Botswana) is told his first 3 messages are free, with links to Discover and unsubscribe');
select t_assert((select body->>'htmlContent' not like '%free%' from net.sent where body->'to'->0->>'email' = 'hello2@test.invalid'),
                'HELLO: Juma (Kenya, messaging is free there) gets no free-messages line');
select t_assert((select body->'include_aliases'->'external_id'->>0 = pg_temp.hid('Kabo')::text
                        and body->'contents'->>'en' like '%free%' from net.sent
                 where url like '%onesignal%' and body->'include_aliases'->'external_id'->>0 = pg_temp.hid('Kabo')::text),
                'HELLO: Kabo''s phone notification goes to him and mentions the free messages');
select t_assert(not exists (select 1 from net.sent where body::text like '%Talker%' or body::text like '%Naledi%' or body::text like '%Hello Naledi%'),
                'HELLO: no other member''s name or message appears');

delete from net.sent;
select t_assert(send_hello_reminders() = 0, 'HELLO: at most one reminder a week');
update unread_email_state set last_hello_reminder_at = now() - interval '8 days' where member_id = pg_temp.hid('Kabo');
update unread_email_state set unsubscribed = true where member_id = pg_temp.hid('Kabo');
select t_assert(send_hello_reminders() = 1, 'HELLO: a week later he is reminded again');
select t_assert((select count(*) = 0 from net.sent where url like '%brevo%') and (select count(*) = 1 from net.sent where url like '%onesignal%'),
                'HELLO: after unsubscribing from emails he gets only the phone notification');
update unread_email_state set hello_reminders_sent = 4, last_hello_reminder_at = now() - interval '30 days' where member_id = pg_temp.hid('Kabo');
select t_assert(send_hello_reminders() = 0, 'HELLO: never more than 4 reminders');
update unread_email_state set hello_reminders_sent = 0, last_hello_reminder_at = null, unsubscribed = false where member_id = pg_temp.hid('Kabo');
insert into member_messages (sender_member_id, recipient_member_id, body) values (pg_temp.hid('Kabo'), pg_temp.hid('Naledi'), 'Dumela');
select t_assert(send_hello_reminders() = 0, 'HELLO: no reminder once he has written to someone');

-- Email budget: on a day with many photo reminders, emails stop but phone notifications go on.
update unread_email_state set hello_reminders_sent = 0, last_hello_reminder_at = null where member_id = pg_temp.hid('Juma');
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
select ('44444444-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid, 'busy' || i || '@test.invalid', now(),
       '{"profile_type":"member_registration","first_name":"Busy","age":30,"gender":"Woman","location":"Kenya","city":"Town","relationship_goal":"Marriage","bio":"x"}'
from generate_series(1, 150) i;
insert into unread_email_state (member_id, last_photo_reminder_at)
select id, now() - interval '1 hour' from members where user_id::text like '44444444-%';
delete from net.sent;
select t_assert(send_hello_reminders() = 1, 'HELLO: Juma is reminded on a busy email day');
select t_assert((select count(*) = 0 from net.sent where url like '%brevo%') and (select count(*) = 1 from net.sent where url like '%onesignal%'),
                'HELLO: 150 photo reminders today leave no email budget, so only the phone notification goes');

delete from vault.decrypted_secrets where name in ('brevo_api_key', 'onesignal_rest_api_key');
update unread_email_state set last_hello_reminder_at = null where member_id = pg_temp.hid('Juma');
select t_assert(send_hello_reminders() = 0, 'HELLO: nothing is sent before the keys are stored');
rollback;

set role anon;
select t_denied('select public.send_hello_reminders()', 'HELLO: visitors cannot trigger reminders');
reset role;
set role authenticated;
select t_denied('select public.send_hello_reminders()', 'HELLO: members cannot trigger reminders');
reset role;
select t_assert((select count(*) = 1 from cron.job where jobname = 'pk-hello-reminders' and schedule = '10 9 * * *'),
                'HELLO: one daily job, even after rerunning the file');
