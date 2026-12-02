-- Behavioural tests for supabase/comeback_reminders.sql (synthetic data only).
\set ON_ERROR_STOP 1
\set QUIET 1
delete from net.sent;
insert into vault.decrypted_secrets (name, decrypted_secret) values ('onesignal_rest_api_key', 'test-push-key')
  on conflict (name) do nothing;
-- Everyone from earlier test files is left out, so only these people count.
insert into unread_email_state (member_id, comeback_sent)
select id, 4 from members on conflict (member_id) do update set comeback_sent = 4;
update members set created_at = least(created_at, now() - interval '30 days');
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('8d8d8d8d-0000-4000-8000-000000000001', 'cb-silent@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Mutale","age":34,"gender":"Man","location":"Zambia","city":"Lusaka","relationship_goal":"Marriage","bio":"x"}'),
 ('8d8d8d8d-0000-4000-8000-000000000002', 'cb-chatty@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Bwalya","age":31,"gender":"Man","location":"Zambia","city":"Lusaka","relationship_goal":"Marriage","bio":"x"}'),
 ('8d8d8d8d-0000-4000-8000-000000000003', 'cb-new@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Newman","age":30,"gender":"Man","location":"Zambia","city":"Lusaka","relationship_goal":"Marriage","bio":"x"}'),
 ('8d8d8d8d-0000-4000-8000-000000000004', 'cb-lady@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Chileshe","age":27,"gender":"Woman","location":"Zambia","city":"Ndola","relationship_goal":"Marriage","bio":"x"}'),
 ('8d8d8d8d-0000-4000-8000-000000000005', 'cb-lady2@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Natasha","age":29,"gender":"Woman","location":"Zambia","city":"Kitwe","relationship_goal":"Marriage","bio":"x"}');
update members set approved = true where user_id::text like '8d8d8d8d-%';
update members set created_at = now() - interval '5 days' where user_id::text in ('8d8d8d8d-0000-4000-8000-000000000001', '8d8d8d8d-0000-4000-8000-000000000002');
update members set created_at = now() - interval '3 days' where user_id::text in ('8d8d8d8d-0000-4000-8000-000000000004', '8d8d8d8d-0000-4000-8000-000000000005');
\set silent `echo "(select id from members where user_id = '8d8d8d8d-0000-4000-8000-000000000001')"`
\set lady `echo "(select id from members where user_id = '8d8d8d8d-0000-4000-8000-000000000004')"`
insert into member_messages (sender_member_id, recipient_member_id, body)
select (select id from members where user_id = '8d8d8d8d-0000-4000-8000-000000000002'), :lady, 'Hello Chileshe';

select t_assert(send_comeback_reminders() = 1, 'COMEBACK: one reminder, to the man who joined days ago and never messaged');
select t_assert((select count(*) = 1 from net.sent where url like '%brevo%' and body->'to'->0->>'email' = 'cb-silent@test.invalid'), 'COMEBACK: the email goes to him, not to men who already chat or joined today');
select t_assert((select body->>'subject' = 'Mutale, 2 new ladies joined this week 💕' from net.sent where url like '%brevo%'), 'COMEBACK: the subject says how many ladies joined');
select t_assert((select body->>'htmlContent' like '%near you%' and body->>'htmlContent' like '%discover.html%'
                    and body->>'htmlContent' like '%unsubscribe.html?t=%' and body->>'htmlContent' like '%Add yours%' from net.sent where url like '%brevo%'),
  'COMEBACK: the email says near you, links to Discover and unsubscribe, and suggests a photo');
select t_assert((select body->'include_aliases'->'external_id'->>0 = (:silent)::text and body->'contents'->>'en' like '2 new ladies%' from net.sent where url like '%onesignal%'),
  'COMEBACK: a phone alert goes to the same man');
select t_assert(send_comeback_reminders() = 0, 'COMEBACK: no second reminder within 7 days');
update unread_email_state set last_comeback_at = now() - interval '8 days' where member_id = :silent;
select t_assert(send_comeback_reminders() = 1, 'COMEBACK: another reminder a week later');
update unread_email_state set last_comeback_at = now() - interval '8 days', comeback_sent = 4 where member_id = :silent;
select t_assert(send_comeback_reminders() = 0, 'COMEBACK: never more than 4');
update unread_email_state set comeback_sent = 0, last_comeback_at = null where member_id = :silent;
insert into member_messages (sender_member_id, recipient_member_id, body) values (:silent, :lady, 'Hi Chileshe 😊');
select t_assert(send_comeback_reminders() = 0, 'COMEBACK: none once he has sent a message');
delete from member_messages where sender_member_id = :silent;
update unread_email_state set unsubscribed = true where member_id = :silent;
select t_assert(send_comeback_reminders() = 0, 'COMEBACK: unsubscribed members get none');
update unread_email_state set unsubscribed = false where member_id = :silent;
update members set created_at = now() - interval '20 days' where user_id::text like '8d8d8d8d-%' and gender = 'Woman';
update members set created_at = least(created_at, now() - interval '30 days') where gender = 'Woman';
select t_assert(send_comeback_reminders() = 0, 'COMEBACK: nothing is sent when no ladies joined this week');
set role anon;
select t_denied('select public.send_comeback_reminders()', 'COMEBACK: visitors cannot trigger reminders');
reset role;
select t_assert((select count(*) = 1 from cron.job where jobname = 'pk-comeback-reminders' and schedule = '20 15 * * *'), 'COMEBACK: one daily job, even after rerunning the file');
